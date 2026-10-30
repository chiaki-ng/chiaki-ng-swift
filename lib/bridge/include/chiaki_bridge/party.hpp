#pragma once

#include <cstddef>
#include <cstdint>
#include <libchiaking/party.hpp>
#include <optional>
#include <string>
#include <vector>

#include "core.hpp"

namespace chiaki_bridge {

struct VoiceMemberFacts {
  std::string account_id;
  std::string online_id;
  bool you;
  bool heard;
  bool talking;
  bool muted;
  bool muted_by_you;
  bool muted_you;
};

struct VoiceStatusFacts {
  libchiaking::party::VoiceChatStage stage;
  std::optional<libchiaking::party::VoiceChatProblem> problem;
  std::vector<VoiceMemberFacts> members;
  bool microphone_muted;
  std::string party_id;
};

using VoiceStatusArrived = void (*)(const VoiceStatusFacts* status,
                                    void* context);
using VoicePlaybackArrived = void (*)(const std::int16_t* samples,
                                      std::size_t count, void* context);

struct VoiceChatOutcome {
  std::optional<libchiaking::party::VoiceJoinRefusal> refusal;
  std::optional<VoiceStatusFacts> last;
  bool closed;
};

class PartyVoiceBridge {
 public:
  static auto available() -> bool;
  static auto run(const Request& request, const Bytes& account_id,
                  const std::string& party_id, bool bridge_only,
                  std::uint64_t handle, VoiceStatusArrived status,
                  VoicePlaybackArrived playback, void* context)
      -> VoiceChatOutcome;
  static auto start_party(const Request& request, const Bytes& account_id,
                          bool bridge_only, std::uint64_t handle,
                          VoiceStatusArrived status,
                          VoicePlaybackArrived playback, void* context)
      -> VoiceChatOutcome;
  static void leave(std::uint64_t handle);
  static void set_microphone_muted(std::uint64_t handle, bool muted);
  static void set_member_muted(std::uint64_t handle,
                               const std::string& account_id, bool muted);
  static auto send_microphone(std::uint64_t handle, const std::int16_t* samples,
                              std::size_t count) -> bool;
};

}  // namespace chiaki_bridge
