#include <charconv>
#include <chrono>
#include <condition_variable>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <span>
#include <system_error>
#include <thread>

#include "boundary.hpp"
#include "chiaki_bridge/party.hpp"
#include "opened.hpp"

namespace chiaki_bridge {

namespace {

constexpr auto leave_wait = std::chrono::seconds{6};
constexpr auto cancel_poll = std::chrono::milliseconds{50};

auto facts_of(const libchiaking::party::VoiceChatStatus& status)
    -> VoiceStatusFacts {
  VoiceStatusFacts facts{status.stage,
                         status.problem,
                         {},
                         status.microphone_muted,
                         status.party_id};
  for (const auto& member : status.members) {
    facts.members.push_back(
        VoiceMemberFacts{std::to_string(member.account_id), member.online_id,
                         member.you, member.heard, member.talking, member.muted,
                         member.muted_by_you, member.muted_you});
  }
  return facts;
}

auto ended(libchiaking::party::VoiceChatStage stage) -> bool {
  return stage == libchiaking::party::VoiceChatStage::left ||
         stage == libchiaking::party::VoiceChatStage::failed;
}

class Relay final : public libchiaking::party::VoiceChatListener {
 public:
  Relay(VoiceStatusArrived status, VoicePlaybackArrived playback,
        void* context) noexcept
      : status_(status), playback_(playback), context_(context) {}

  void on_status(const libchiaking::party::VoiceChatStatus& status) override {
    const auto facts = facts_of(status);
    {
      std::lock_guard lock{mutex_};
      last_ = facts;
    }
    changed_.notify_all();
    if (status_ != nullptr) {
      status_(&facts, context_);
    }
  }

  void on_playback(std::span<const std::int16_t> samples) override {
    if (playback_ != nullptr) {
      playback_(samples.data(), samples.size(), context_);
    }
  }

  auto wait_for_end(std::chrono::milliseconds limit) -> bool {
    std::unique_lock lock{mutex_};
    return changed_.wait_for(lock, limit,
                             [this] { return last_ && ended(last_->stage); });
  }

  auto last() -> std::optional<VoiceStatusFacts> {
    std::lock_guard lock{mutex_};
    return last_;
  }

 private:
  VoiceStatusArrived status_;
  VoicePlaybackArrived playback_;
  void* context_;
  std::mutex mutex_;
  std::condition_variable changed_;
  std::optional<VoiceStatusFacts> last_;
};

class Visits {
 public:
  static auto shared() -> Visits& {
    static Visits visits;
    return visits;
  }

  auto add(std::uint64_t handle,
           std::shared_ptr<libchiaking::party::VoiceChat> visit) -> bool {
    std::lock_guard lock{mutex_};
    if (const auto muted = pending_mutes_.find(handle);
        muted != pending_mutes_.end()) {
      visit->set_microphone_muted(muted->second);
      pending_mutes_.erase(muted);
    }
    running_[handle] = std::move(visit);
    return pending_leaves_.erase(handle) > 0;
  }

  void set_microphone_muted(std::uint64_t handle, bool muted) {
    std::lock_guard lock{mutex_};
    const auto found = running_.find(handle);
    if (found == running_.end()) {
      pending_mutes_[handle] = muted;
      return;
    }
    found->second->set_microphone_muted(muted);
  }

  void leave(std::uint64_t handle) {
    std::shared_ptr<libchiaking::party::VoiceChat> visit;
    {
      std::lock_guard lock{mutex_};
      const auto found = running_.find(handle);
      if (found == running_.end()) {
        pending_leaves_.insert(handle);
        return;
      }
      visit = found->second;
    }
    visit->leave();
  }

  void remove(std::uint64_t handle) {
    std::lock_guard lock{mutex_};
    running_.erase(handle);
  }

  auto find(std::uint64_t handle)
      -> std::shared_ptr<libchiaking::party::VoiceChat> {
    std::lock_guard lock{mutex_};
    const auto found = running_.find(handle);
    return found == running_.end() ? nullptr : found->second;
  }

 private:
  std::mutex mutex_;
  std::map<std::uint64_t, std::shared_ptr<libchiaking::party::VoiceChat>>
      running_;
  std::set<std::uint64_t> pending_leaves_;
  std::map<std::uint64_t, bool> pending_mutes_;
};

template <class Open>
auto run_visit(const Request& request, const Bytes& account_id,
               std::uint64_t handle, VoiceStatusArrived status,
               VoicePlaybackArrived playback, void* context, Open open)
    -> VoiceChatOutcome {
  VoiceChatOutcome closed{};
  closed.closed = true;
  return Boundary::fenced(closed, [&]() -> VoiceChatOutcome {
    const auto opened = Opened::shared();
    if (!opened) {
      return closed;
    }
    VoiceChatOutcome outcome{};
    const auto user = opened->user(account_id);
    if (!user) {
      outcome.refusal = libchiaking::party::VoiceJoinRefusal::signed_out;
      return outcome;
    }
    Relay relay{status, playback, context};
    auto joined = open(opened->chiaki().party_voice(), *user, relay);
    if (!joined) {
      outcome.refusal = joined.error();
      return outcome;
    }
    std::shared_ptr<libchiaking::party::VoiceChat> visit{
        std::move(joined.value())};
    if (Visits::shared().add(handle, visit)) {
      visit->leave();
    }
    while (!relay.wait_for_end(cancel_poll)) {
      if (request.cancelled()) {
        visit->leave();
        static_cast<void>(relay.wait_for_end(leave_wait));
        break;
      }
    }
    Visits::shared().remove(handle);
    while (visit.use_count() > 1) {
      std::this_thread::sleep_for(std::chrono::milliseconds{1});
    }
    visit.reset();
    outcome.last = relay.last();
    return outcome;
  });
}

}  // namespace

auto PartyVoiceBridge::available() -> bool {
  return Boundary::fenced(false, []() -> bool {
    const auto opened = Opened::shared();
    return opened && opened->chiaki().party_voice().available();
  });
}

auto PartyVoiceBridge::run(const Request& request, const Bytes& account_id,
                           const std::string& party_id, bool bridge_only,
                           std::uint64_t handle, VoiceStatusArrived status,
                           VoicePlaybackArrived playback, void* context)
    -> VoiceChatOutcome {
  return run_visit(request, account_id, handle, status, playback, context,
                   [&](libchiaking::party::PartyVoice& voice,
                       libchiaking::users::PsUser& user, Relay& relay) {
                     return voice.join(user, party_id, relay,
                                       {.bridge_only = bridge_only});
                   });
}

auto PartyVoiceBridge::start_party(const Request& request,
                                   const Bytes& account_id, bool bridge_only,
                                   std::uint64_t handle,
                                   VoiceStatusArrived status,
                                   VoicePlaybackArrived playback, void* context)
    -> VoiceChatOutcome {
  return run_visit(
      request, account_id, handle, status, playback, context,
      [bridge_only](libchiaking::party::PartyVoice& voice,
                    libchiaking::users::PsUser& user, Relay& relay) {
        return voice.start_party(user, relay, {.bridge_only = bridge_only});
      });
}

void PartyVoiceBridge::leave(std::uint64_t handle) {
  Boundary::fenced(false, [&] {
    Visits::shared().leave(handle);
    return true;
  });
}

void PartyVoiceBridge::set_microphone_muted(std::uint64_t handle, bool muted) {
  Boundary::fenced(false, [&] {
    Visits::shared().set_microphone_muted(handle, muted);
    return true;
  });
}

void PartyVoiceBridge::set_member_muted(std::uint64_t handle,
                                        const std::string& account_id,
                                        bool muted) {
  Boundary::fenced(false, [&] {
    std::uint64_t account{};
    const auto* const end = account_id.data() + account_id.size();
    const auto parsed = std::from_chars(account_id.data(), end, account);
    if (parsed.ec != std::errc{} || parsed.ptr != end) {
      return false;
    }
    if (const auto visit = Visits::shared().find(handle)) {
      visit->set_member_muted(account, muted);
    }
    return true;
  });
}

auto PartyVoiceBridge::send_microphone(std::uint64_t handle,
                                       const std::int16_t* samples,
                                       std::size_t count) -> bool {
  if (samples == nullptr ||
      count != libchiaking::party::VoiceChat::samples_per_frame) {
    return false;
  }
  return Boundary::fenced(false, [&]() -> bool {
    const auto visit = Visits::shared().find(handle);
    if (!visit) {
      return false;
    }
    return visit->send_microphone(
        std::span<const std::int16_t,
                  libchiaking::party::VoiceChat::samples_per_frame>{
            samples, libchiaking::party::VoiceChat::samples_per_frame});
  });
}

}  // namespace chiaki_bridge
