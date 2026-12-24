#ifndef CHIAKI_VIDEO_PRESENT_TIMING_HPP
#define CHIAKI_VIDEO_PRESENT_TIMING_HPP

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>

namespace video {

/// When one frame passed each step from reaching the surface to the screen,
/// in CACurrentMediaTime seconds; a step that did not happen stays 0.
struct FrameStages {
  double offered{};
  /// The display tick that took the frame.
  double ticked{};
  /// When the tick asked the frame to be on screen.
  double target{};
  /// When drawing started on the render queue.
  double started{};
  double committed{};
  double gpu_start{};
  double gpu_end{};
  double presented{};
};

/// How long decoded frames took to reach the screen over one run of
/// PresentTiming::window presented frames, and how far apart they landed.
struct PresentTimingSummary {
  /// Counts up with each finished run; 0 until the first one.
  std::uint64_t sequence{};
  double mean_ms{};
  double p95_ms{};
  double best_ms{};
  /// Gaps between presentations near 8, 17, 25 and 33 or more ms.
  std::array<std::uint32_t, 4> intervals{};
  /// Mean milliseconds spent queued, waiting for the render queue, waiting for
  /// the GPU, on the GPU, and from the GPU finishing to the screen; then the
  /// mean distance from the tick to its target time.
  std::array<double, 6> stages_ms{};
};

/// Measures the time from a decoded frame reaching the surface to the
/// drawable's presented time, and the steps in between, summarised every
/// PresentTiming::window frames.
class PresentTiming {
 public:
  static constexpr std::size_t window = 300;

  /// Records one frame's steps. A frame with no offered or presented time,
  /// such as one that was never shown, is ignored.
  void note(const FrameStages& frame) noexcept {
    const double offered = frame.offered;
    const double presented = frame.presented;
    if (offered <= 0 || presented <= 0 || presented < offered) return;
    const auto span = [](double from, double to) {
      return from > 0 && to >= from ? (to - from) * 1000 : 0.0;
    };
    stage_totals_[0] += span(offered, frame.ticked);
    stage_totals_[1] += span(frame.ticked, frame.started);
    stage_totals_[2] += span(frame.committed, frame.gpu_start);
    stage_totals_[3] += span(frame.gpu_start, frame.gpu_end);
    stage_totals_[4] += span(frame.gpu_end, presented);
    stage_totals_[5] += span(frame.ticked, frame.target);
    if (last_presented_ > 0) {
      const double gap_ms = (presented - last_presented_) * 1000;
      const std::size_t bucket = gap_ms < 12.5   ? 0
                                 : gap_ms < 20.8 ? 1
                                 : gap_ms < 29.2 ? 2
                                                 : 3;
      ++intervals_[bucket];
    }
    last_presented_ = presented;
    samples_[count_++] = (presented - offered) * 1000;
    if (count_ == window) summarise();
  }

  /// Forgets the run in progress, as when a stream starts again.
  void reset() noexcept {
    count_ = 0;
    last_presented_ = 0;
    intervals_ = {};
    stage_totals_ = {};
  }

  /// The last finished run.
  auto summary() const noexcept -> PresentTimingSummary { return summary_; }

 private:
  void summarise() noexcept {
    double total = 0;
    for (std::size_t i = 0; i < count_; ++i) total += samples_[i];
    std::sort(samples_.begin(), samples_.begin() + count_);
    summary_.sequence += 1;
    summary_.mean_ms = total / static_cast<double>(count_);
    summary_.p95_ms = samples_[(count_ * 95) / 100];
    summary_.best_ms = samples_[0];
    summary_.intervals = intervals_;
    for (std::size_t i = 0; i < stage_totals_.size(); ++i)
      summary_.stages_ms[i] = stage_totals_[i] / static_cast<double>(count_);
    count_ = 0;
    intervals_ = {};
    stage_totals_ = {};
  }

  std::array<double, window> samples_{};
  std::size_t count_{};
  double last_presented_{};
  std::array<std::uint32_t, 4> intervals_{};
  std::array<double, 6> stage_totals_{};
  PresentTimingSummary summary_{};
};

}  // namespace video

#endif
