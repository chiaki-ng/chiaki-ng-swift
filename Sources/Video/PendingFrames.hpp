#pragma once

#ifdef __cplusplus
#include <CoreVideo/CoreVideo.h>

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <utility>

#include "Owned.hpp"

namespace video {

using PixelBuffer = Owned<CVPixelBufferRef>;

class PendingFrames {
 public:
  enum class Offer : std::uint8_t {
    queued,
    generated_refused,
    generated_replaced,
    decoded_replaced,
  };

  /// A frame taken for presentation, with when it reached the surface.
  struct Taken {
    PixelBuffer surface;
    double offered{};
  };

  /// Sets how many frames may wait, from two up to five. Two keep on-arrival
  /// and paced presentation at their latency. While frames are generated, the
  /// frames generated before a decoded one arrive with it, so room for them and
  /// one more keeps any from being dropped before the refreshes show them.
  /// Shrinking drops the oldest frames beyond the new limit.
  void set_capacity(std::size_t capacity) noexcept {
    capacity_ = std::clamp<std::size_t>(capacity, 2, frames_.size());
    overfull_ = 0;
    while (count_ > capacity_) {
      remove(0);
    }
  }

  auto offer(PixelBuffer surface, bool generated, double offered = 0) noexcept
      -> Offer {
    auto outcome = Offer::queued;
    if (count_ == capacity_) {
      std::size_t drop = count_;
      for (std::size_t index = 0; index < count_; ++index) {
        if (frames_[index].generated) {
          drop = index;
          break;
        }
      }
      if (drop == count_) {
        if (generated) {
          return Offer::generated_refused;
        }
        drop = 0;
      }
      outcome = frames_[drop].generated ? Offer::generated_replaced
                                        : Offer::decoded_replaced;
      remove(drop);
    }
    frames_[count_] = Frame{std::move(surface), generated, offered};
    ++count_;
    if (!generated && outcome == Offer::queued) {
      outcome = catch_up(offered);
    }
    return outcome;
  }

  auto take() noexcept -> std::optional<Taken> {
    if (count_ == 0) {
      return std::nullopt;
    }
    Taken taken{std::move(frames_[0].surface), frames_[0].offered};
    remove(0);
    return taken;
  }

  void clear() noexcept {
    frames_ = {};
    count_ = 0;
    overfull_ = 0;
  }

  auto empty() const noexcept -> bool { return count_ == 0; }

 private:
  struct Frame {
    PixelBuffer surface;
    bool generated{};
    double offered{};
  };

  /// How long every decoded frame must find a frame more waiting before the
  /// oldest are dropped, in seconds.
  static constexpr double catch_up_after = 0.25;

  /// While frames are generated, a decoded frame arrives with the frames
  /// generated before it, as many as the refreshes until the next one show.
  /// One frame more left waiting, as after a missed refresh, would stay and
  /// hold back every frame after it, so once every decoded frame for a
  /// quarter of a second has found one, the oldest waiting frames are
  /// dropped. Frames bunched by the network leave one only for a moment,
  /// and are kept.
  auto catch_up(double offered) noexcept -> Offer {
    const std::size_t burst = capacity_ - 1;
    if (capacity_ <= 2 || count_ <= burst) {
      overfull_ = 0;
      return Offer::queued;
    }
    if (overfull_ == 0) {
      overfull_ = 1;
      overfull_since_ = offered;
      return Offer::queued;
    }
    if (offered - overfull_since_ < catch_up_after) {
      return Offer::queued;
    }
    overfull_ = 0;
    const auto outcome = frames_[0].generated ? Offer::generated_replaced
                                              : Offer::decoded_replaced;
    while (count_ > burst) {
      remove(0);
    }
    return outcome;
  }

  void remove(std::size_t index) noexcept {
    for (std::size_t next = index; next + 1 < count_; ++next) {
      frames_[next] = std::move(frames_[next + 1]);
    }
    frames_[count_ - 1] = Frame{};
    --count_;
  }

  std::array<Frame, 5> frames_{};
  std::size_t capacity_{2};
  std::size_t count_{};
  std::size_t overfull_{};
  double overfull_since_{};
};

}  // namespace video

#endif
