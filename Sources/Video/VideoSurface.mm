#import "VideoSurface.h"

#import <IOSurface/IOSurfaceRef.h>
#import <Metal/Metal.h>
#if __has_include(<MetalFX/MetalFX.h>)
#import <MetalFX/MetalFX.h>
#define CN_METALFX 1
#else
#define CN_METALFX 0
#endif
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <QuartzCore/CAMetalLayer.h>
#include <os/log.h>
#include <os/signpost.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <memory>
#include <mutex>
#include <optional>
#include <utility>
#include <vector>

#import "AnnexBSample.h"
#import "LightLevelWindow.hpp"
#import "Owned.hpp"
#import "PendingFrames.hpp"
#import "PresentTiming.hpp"
#import "UpscalerNetwork.h"

namespace video {

struct ColourConfig {
  std::uint32_t tenBit;
  std::uint32_t fullRange;
  std::uint32_t bt2020;
  std::uint32_t pq;
  std::uint32_t toneMap;
  std::uint32_t diagnosticMode;
  float referenceWhiteNits;
  std::uint32_t adjust;
  float brightness;
  float contrast;
  float saturation;
  float gamma;
  std::uint32_t deband;
  std::uint32_t frame;
  float headroom;
  float contentPeak;
  float markerX;
  float markerY;
};

constexpr std::uint32_t lightLevelInterval = 6;
constexpr double lightSampleBudget = 262144;
/// The peak an HDR stream with no metadata is taken to reach before its brightness is measured, in
/// nits.
constexpr double assumedContentPeak = 1000;
constexpr std::size_t lightBufferCount = 3;

using MetalTexture = Owned<CVMetalTextureRef>;
using TextureCache = Owned<CVMetalTextureCacheRef>;

}  // namespace video

@interface CNDisplayLinkThread : NSObject
- (instancetype)initWithLink:(CAMetalDisplayLink *)link;
- (void)performWithLink:(void (^)(CAMetalDisplayLink *link))block;
- (void)close;
/// Closes the link and returns once it is invalidated, so the layer can hand out drawables again.
- (void)closeAndWait;
@end

@implementation CNDisplayLinkThread {
  CAMetalDisplayLink *_link;
  NSThread *_thread;
  std::mutex _lock;
  CFRunLoopRef _runLoop;
  BOOL _closed;
  BOOL _finished;
  dispatch_semaphore_t _invalidated;
}

- (instancetype)initWithLink:(CAMetalDisplayLink *)link {
  self = [super init];
  if (!self) {
    return nil;
  }
  _link = link;
  _invalidated = dispatch_semaphore_create(0);
  _thread = [[NSThread alloc] initWithTarget:self selector:@selector(run) object:nil];
  _thread.name = @"io.github.chiaki-ng.display-link";
  _thread.qualityOfService = NSQualityOfServiceUserInteractive;
  [_thread start];
  return self;
}

- (BOOL)attachToCurrentRunLoop {
  const std::lock_guard lock(_lock);
  if (_closed) {
    _link.delegate = nil;
    [_link invalidate];
    dispatch_semaphore_signal(_invalidated);
    return NO;
  }
  NSRunLoop *runLoop = NSRunLoop.currentRunLoop;
  [runLoop addPort:[NSMachPort port] forMode:NSDefaultRunLoopMode];
  [_link addToRunLoop:runLoop forMode:NSDefaultRunLoopMode];
  _runLoop = runLoop.getCFRunLoop;
  CFRetain(_runLoop);
  return YES;
}

- (void)run {
  @autoreleasepool {
    if (![self attachToCurrentRunLoop]) {
      return;
    }
  }
  while (!_finished) {
    @autoreleasepool {
      CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1.0e10, false);
    }
  }
}

- (void)performWithLink:(void (^)(CAMetalDisplayLink *link))block {
  const std::lock_guard lock(_lock);
  if (_closed) {
    return;
  }
  CAMetalDisplayLink *link = _link;
  if (!_runLoop) {
    block(link);
    return;
  }
  CFRunLoopPerformBlock(_runLoop, kCFRunLoopDefaultMode, ^{
    block(link);
  });
  CFRunLoopWakeUp(_runLoop);
}

- (void)close {
  CFRunLoopRef runLoop = NULL;
  {
    const std::lock_guard lock(_lock);
    if (_closed) {
      return;
    }
    _closed = YES;
    runLoop = std::exchange(_runLoop, nullptr);
  }
  if (!runLoop) {
    return;
  }
  CFRunLoopPerformBlock(runLoop, kCFRunLoopDefaultMode, ^{
    [self finish];
  });
  CFRunLoopWakeUp(runLoop);
  CFRelease(runLoop);
}

- (void)closeAndWait {
  [self close];
  dispatch_semaphore_wait(_invalidated, DISPATCH_TIME_FOREVER);
  dispatch_semaphore_signal(_invalidated);
}

- (void)finish {
  _link.delegate = nil;
  [_link invalidate];
  dispatch_semaphore_signal(_invalidated);
  _finished = YES;
  CFRunLoopStop(CFRunLoopGetCurrent());
}

- (void)dealloc {
  if (_runLoop) {
    CFRelease(_runLoop);
  }
}

@end

#if !TARGET_OS_OSX
/// The target of the refresh rate hint, whose ticks do nothing: the link only tells the system the
/// rate.
@interface CNRefreshRateHintTarget : NSObject
- (void)tick:(CADisplayLink *)link;
@end

@implementation CNRefreshRateHintTarget
- (void)tick:(CADisplayLink *)link {
}
@end
#endif

@implementation CNVideoSurface {
  CAMetalLayer *_metal;
  CNDisplayLinkThread *_displayLink;
#if !TARGET_OS_OSX
  // Main thread only: outside paced presentation, asks the system to refresh the screen at the
  // stream's rate. Without it, frames drawn on arrival can land on every other refresh.
  CADisplayLink *_refreshRateHint;
#endif
  std::atomic<NSInteger> _presentationFrameRate;
  std::atomic<NSInteger> _ticksPerFrame;
  // When the last frame taken while paced is to reach the screen, guarded by _lock
  CFTimeInterval _lastFrameTarget;
  // Frames drawn so far, numbering each, on the render queue
  std::uint64_t _renderedFrames;
  // Guarded by _motionLock: the motion a drawable the system dropped was the first to show and
  // that drawable's number, for the next one drawn after it to reach the screen, and the number of
  // the latest drawn to reach it. Presented handlers need not run in the order frames were drawn
  std::mutex _motionLock;
  struct ReportedFrame {
    std::uint64_t number;
    /// 0 not reported yet, 1 dropped, 2 shown
    int state;
    double presented;
    /// Marks of dropped drawables before it, waiting for it to be reported
    video::MotionMarks waiting;
    /// Whether a dropped drawable before it held a new picture, which it is then the first to show
    bool change;
  };
  std::array<ReportedFrame, 64> _reportedFrames;
  id<MTLComputePipelineState> _statisticsPipeline;
  /// The statistics drawn into the picture and where, from 0 to 1 with the origin at the top left;
  /// under _lock, and the image only on the main thread.
  id<MTLTexture> _statisticsTexture;
  CGRect _statisticsRect;
  video::Owned<CGImageRef> _statisticsImage;
  std::atomic<bool> _statisticsOverPicture;
  /// Where the statistics show, in window coordinates with the origin at the top left; main thread.
  CGRect _statisticsWindowFrame;
  /// When a frame was last drawn, in CACurrentMediaTime seconds.
  std::atomic<double> _lastDrawn;
  id _fullScreenEntered;
  id _fullScreenExited;
  /// Observers for changes of the screen's parameters, which include its EDR headroom, and of the
  /// window's screen.
  id _screenParametersChanged;
  id _windowScreenChanged;
  /// Observer of Low Power Mode, which changes how fast the screen goes on iPhone and iPad.
  id _powerStateChanged;
  /// Set on the main thread whenever the view is laid out, which a change to or from full screen
  /// does.
  std::atomic<bool> _windowed;
  std::atomic<NSInteger> _presentationMode;
  // Guarded by _lock: a display link is attached to the layer, so nextDrawable must not be called.
  BOOL _linkAttached;
  os_log_t _signposts;
  id<MTLCommandQueue> _queue;
  id<MTLComputePipelineState> _pipeline;
  id<MTLComputePipelineState> _nativePipeline;
  id<MTLComputePipelineState> _fsrcnnColourPipeline;
  id<MTLComputePipelineState> _clampPipeline;
  id<MTLComputePipelineState> _lightPipeline;
  MPSNNGraph *_fsrcnnGraph;
#if CN_METALFX
  id<MTLFXSpatialScaler> _spatialScaler;
#endif
  id<MTLTexture> _spatialInput;
  id<MTLDevice> _device;
  video::TextureCache _cache;
  dispatch_queue_t _renderQueue;
  std::mutex _lock;
  video::PendingFrames _pending;
  video::PresentTiming _presentTiming;
  BOOL _rendering;
  BOOL _closed;
  BOOL _didPresent;
  std::atomic<NSUInteger> _submitted;
  std::atomic<NSUInteger> _completed;
  std::atomic<NSUInteger> _rejected;
  std::atomic<NSUInteger> _noDrawable;
  std::atomic<NSUInteger> _generatedDrops;
  std::atomic<NSUInteger> _replacedFrames;
  std::atomic<NSUInteger> _idleTicks;
  std::atomic<NSUInteger> _refreshTicks;
  std::atomic<NSUInteger> _refreshTickMicroseconds;
  // The rate asked for at each counted tick times its gap in microseconds, summed
  std::atomic<NSUInteger> _requestedTickRates;
  // When the last tick was due on screen, or 0 once a new display link starts
  std::atomic<CFTimeInterval> _lastTickTarget;
  std::atomic<NSUInteger> _deadlineMisses;
  NSInteger _gpuError;
  NSUInteger _spatialInputWidth;
  NSUInteger _spatialInputHeight;
  NSUInteger _spatialOutputWidth;
  NSUInteger _spatialOutputHeight;
  BOOL _spatialHDR;
  BOOL _layerHDR;
  CNToneMapSource _toneMapSource;
  double _contentPeakNits;
  /// The brightest an HDR stream measured since it started, in nits, under _lock; 0 before the
  /// first measurement. Tone mapping follows it when the stream sends no HDR metadata.
  double _measuredPeakNits;
  /// The brightest tone peak of each of the last half-second spans, under _lock: a level counts
  /// toward the measured peak once it held in every one, about two seconds whatever the frame
  /// rate, so damage carried from frame to frame until a loss recovers does not set it.
  std::array<double, 4> _recentTonePeaks;
  std::size_t _recentTonePeakCount;
  double _tonePeakSpanStart;
  double _tonePeakSpanTop;
  /// Whether the frames are HDR, so their measured light counts toward the peak; under _lock.
  BOOL _measuresPeak;
  /// The HDR metadata the stream last stated, by its SEI messages or the decoder's attachments,
  /// which holds until it states something else or a new stream starts; under _lock.
  NSData *_streamMastering;
  NSData *_streamLight;
  double _screenHeadroom;
  BOOL _usedFSRCNN;
  BOOL _fsrcnnAllowed;
  BOOL _fsrcnnBudgetFallback;
  CNVideoDiagnosticMode _videoDiagnosticMode;
  CNPictureAdjustment _pictureAdjustment;
  std::uint32_t _frameCounter;
  NSUInteger _sourceWidth;
  NSUInteger _sourceHeight;
  NSUInteger _outputWidth;
  NSUInteger _outputHeight;
  BOOL _inputTenBit;
  BOOL _inputPQ;
  BOOL _inputBT2020;
  BOOL _colourKnown;
  OSType _colourPixel;
  size_t _colourWidth;
  size_t _colourHeight;
  video::Owned<CFTypeRef> _colourTransfer;
  BOOL _colourPQ;
  BOOL _colourBT2020;
  double _gpuMilliseconds;
  CGPoint _marker;
  BOOL _markerFollowsPointer;
  BOOL _markerShown;
  BOOL _measuresLight;
  video::LightLevelWindow _light;
  std::array<id<MTLBuffer>, video::lightBufferCount> _lightBuffers;
  std::array<bool, video::lightBufferCount> _lightBufferBusy;
  /// Which stream each light buffer measured, under _lock: counted up for a new stream and when the
  /// frames turn HDR or SDR, so a measurement still on the GPU then does not count toward the next.
  std::array<std::uint64_t, video::lightBufferCount> _lightGeneration;
  std::uint64_t _streamGeneration;
  /// The headroom tone mapping filled for each light buffer's frame, under _lock, so what reached
  /// the screen is told as a share of what it could show then.
  std::array<double, video::lightBufferCount> _lightHeadroom;
  std::size_t _lightBufferIndex;
#if TARGET_OS_OSX
  NSTrackingArea *_markerTracking;
#endif
}

#if !TARGET_OS_OSX
+ (Class)layerClass {
  return CAMetalLayer.class;
}
#endif

- (void)readColourOf:(CVPixelBufferRef)surface pixel:(OSType)pixel {
  auto transfer = video::Owned<CFTypeRef>::adopting(
      CVBufferCopyAttachment(surface, kCVImageBufferTransferFunctionKey, nullptr));
  const size_t width = CVPixelBufferGetWidth(surface);
  const size_t height = CVPixelBufferGetHeight(surface);
  const BOOL sameTransfer =
      transfer.get() == _colourTransfer.get() ||
      (transfer && _colourTransfer && CFEqual(transfer.get(), _colourTransfer.get()));
  if (_colourKnown && sameTransfer && pixel == _colourPixel && width == _colourWidth &&
      height == _colourHeight) {
    return;
  }
  const auto primaries = video::Owned<CFTypeRef>::adopting(
      CVBufferCopyAttachment(surface, kCVImageBufferColorPrimariesKey, nullptr));
  _colourBT2020 = primaries && CFEqual(primaries.get(), kCVImageBufferColorPrimaries_ITU_R_2020);
  _colourPQ = transfer && CFEqual(transfer.get(), kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ);
  _colourTransfer = std::move(transfer);
  _colourPixel = pixel;
  _colourWidth = width;
  _colourHeight = height;
  _colourKnown = YES;
}

- (void)applyToneMappingFor:(BOOL)pq {
  if (!pq) {
    if (_toneMapSource != CNToneMapSourceNone) {
      [self noteToneMapSource:CNToneMapSourceNone peak:0];
    }
    return;
  }
  double stated = 0;
  double measured = 0;
  {
    // What the stream stated, by its SEI messages or the decoder's attachments, which the player
    // hands on for the stream's own frames
    const std::lock_guard lock(_lock);
    stated = [self contentPeakFromMastering:_streamMastering light:_streamLight];
    measured = _measuredPeakNits;
  }
  if (stated > 0) {
    [self noteToneMapSource:CNToneMapSourceStream peak:stated];
    return;
  }
  // Without metadata the picture is as bright as the game and the console's HDR settings make it.
  // A common peak is assumed, raised to the brightest measured once something brighter shows; it
  // only rises while the stream lasts, so the picture does not pump
  if (measured > video::assumedContentPeak) {
    [self noteToneMapSource:CNToneMapSourceMeasured peak:measured];
  } else {
    [self noteToneMapSource:CNToneMapSourceDefault peak:video::assumedContentPeak];
  }
}

- (NSUInteger)noteStreamMastering:(nullable NSData *)mastering light:(nullable NSData *)light {
  const std::lock_guard lock(_lock);
  return [self keepStreamMastering:mastering light:light];
}

/// Keeps HDR metadata the stream stated, by its SEI messages or the decoder's attachments, when
/// it is what HDR can carry; under _lock. Nothing else takes back what was stated.
- (NSUInteger)keepStreamMastering:(nullable NSData *)mastering light:(nullable NSData *)light {
  NSUInteger kept = 0;
  if (CNHDRMasteringPlausible(mastering)) {
    _streamMastering = mastering;
    kept |= 1;
  }
  if (CNHDRLightPlausible(light)) {
    _streamLight = light;
    kept |= 2;
  }
  return kept;
}

/// Reads the headroom tone mapping fills: all of what the screen shows now, as values above it are
/// clamped, or on a reference display what it reproduces without clamping or tone mapping of its
/// own, which can be less.
- (void)refreshScreenHeadroom {
  dispatch_async(dispatch_get_main_queue(), ^{
#if TARGET_OS_OSX
    NSScreen *screen = self.window.screen ?: NSScreen.mainScreen;
    const double reference = screen.maximumReferenceExtendedDynamicRangeColorComponentValue;
    double headroom = screen ? screen.maximumExtendedDynamicRangeColorComponentValue : 1;
    if (reference > 0) {
      headroom = std::min(headroom, reference);
    }
#else
    double headroom = self.window.screen ? self.window.screen.currentEDRHeadroom : 1;
#endif
    const std::lock_guard lock(self->_lock);
    self->_screenHeadroom = std::max(1.0, headroom);
  });
}

- (double)contentPeakFromMastering:(NSData *)mastering light:(NSData *)light {
  const auto *cll = static_cast<const std::uint8_t *>(light.bytes);
  if (light.length >= 2) {
    const auto maxCLL = static_cast<std::uint16_t>(cll[0] << 8 | cll[1]);
    if (maxCLL > 0) {
      return maxCLL;
    }
  }
  const auto *volume = static_cast<const std::uint8_t *>(mastering.bytes);
  if (mastering.length >= 20) {
    const std::uint32_t peak = static_cast<std::uint32_t>(volume[16]) << 24 |
                               static_cast<std::uint32_t>(volume[17]) << 16 |
                               static_cast<std::uint32_t>(volume[18]) << 8 | volume[19];
    if (peak > 0) {
      return peak / 10000.0;
    }
  }
  return 0;
}

- (void)noteToneMapSource:(CNToneMapSource)source peak:(double)peak {
  const std::lock_guard lock(_lock);
  _toneMapSource = source;
  _contentPeakNits = peak;
}

- (nullable instancetype)initWithShader:(NSString *)shader fsrcnnWeights:(NSData *)fsrcnnWeights {
  self = [super initWithFrame:CGRectMake(0, 0, 1280, 720)];
  if (!self) {
    return nil;
  }
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  _device = device;
  _fsrcnnAllowed = YES;
  _pictureAdjustment = CNPictureAdjustment{0, 1, 1, 1, 203, NO};
  NSError *error = nil;
  id<MTLLibrary> library = [device newLibraryWithSource:shader options:nil error:&error];
  _pipeline =
      [device newComputePipelineStateWithFunction:[library newFunctionWithName:@"colour_planes"]
                                            error:&error];
  _nativePipeline = [device
      newComputePipelineStateWithFunction:[library newFunctionWithName:@"colour_planes_native"]
                                    error:&error];
  _fsrcnnGraph = [CNUpscalerNetwork graphOnDevice:device weights:fsrcnnWeights];
  _fsrcnnColourPipeline =
      [device newComputePipelineStateWithFunction:[library newFunctionWithName:@"fsrcnn_colour"]
                                            error:&error];
  _clampPipeline =
      [device newComputePipelineStateWithFunction:[library newFunctionWithName:@"clamp_highlights"]
                                            error:&error];
  // Without it the statistics only show over the picture
  _statisticsPipeline =
      [device newComputePipelineStateWithFunction:[library newFunctionWithName:@"blend_statistics"]
                                            error:nil];
  if ([device supportsFamily:MTLGPUFamilyApple7] || [device supportsFamily:MTLGPUFamilyMac2]) {
    _lightPipeline =
        [device newComputePipelineStateWithFunction:[library newFunctionWithName:@"light_levels"]
                                              error:&error];
  }
  _marker = CGPointMake(0.5, 0.5);
  _queue = [device newCommandQueue];
  if (!_pipeline || !_nativePipeline || !_fsrcnnGraph || !_fsrcnnColourPipeline ||
      !_clampPipeline || !_queue ||
      CVMetalTextureCacheCreate(nullptr, nullptr, device, nullptr, _cache.out()) !=
          kCVReturnSuccess) {
    return nil;
  }
  _renderQueue = dispatch_queue_create("io.github.chiaki-ng.video-render",
                                       dispatch_queue_attr_make_with_qos_class(
                                           DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
  _signposts = os_log_create("io.github.chiaki-ng.video", "Render");
#if TARGET_OS_OSX
  _metal = [CAMetalLayer layer];
#else
  _metal = (CAMetalLayer *)self.layer;
#endif
  _metal.device = device;
  _metal.pixelFormat = MTLPixelFormatRGBA16Float;
  _metal.framebufferOnly = NO;
  _metal.maximumDrawableCount = 2;
  _metal.allowsNextDrawableTimeout = YES;
#if TARGET_OS_OSX
  _metal.displaySyncEnabled = YES;
#endif
  _presentationMode.store(CNPresentationModeSynced, std::memory_order_relaxed);
  // A change of mode matches the drawables to it, and the mode it starts in is matched here, before
  // anything asks for a drawable
  [self matchDrawablesToMode];
  const auto space = video::Owned<CGColorSpaceRef>::adopting(
      CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB));
  _metal.colorspace = space.get();
#if TARGET_OS_OSX
  self.wantsLayer = YES;
  self.layer = _metal;
#endif
  _presentationFrameRate.store(60, std::memory_order_relaxed);
  _ticksPerFrame.store(1, std::memory_order_relaxed);
  [self updateRefreshRateHint];
  return self;
}

/// Starts, retunes or stops the refresh rate hint on the main thread to match the presentation
/// mode and frame rate: it runs only outside paced presentation, where no display link sets the
/// rate.
- (void)updateRefreshRateHint {
#if !TARGET_OS_OSX
  dispatch_async(dispatch_get_main_queue(), ^{
    BOOL wanted = NO;
    {
      const std::lock_guard lock(self->_lock);
      wanted = !self->_closed &&
               self->_presentationMode.load(std::memory_order_relaxed) != CNPresentationModePaced;
    }
    if (!wanted) {
      [self->_refreshRateHint invalidate];
      self->_refreshRateHint = nil;
      return;
    }
    const float rate =
        static_cast<float>(self->_presentationFrameRate.load(std::memory_order_relaxed));
    if (!self->_refreshRateHint) {
      CNRefreshRateHintTarget *target = [CNRefreshRateHintTarget new];
      self->_refreshRateHint = [CADisplayLink displayLinkWithTarget:target
                                                           selector:@selector(tick:)];
      [self->_refreshRateHint addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    // As fast as the screen goes, so a frame drawn on arrival waits as little as it can for a
    // refresh, and never slower than 60, where that wait grows long. The system can hold the screen
    // at 60 Hz while it still reports its fastest, as with Limit Frame Rate on or once the device
    // warms, so the request is left open down to 60: asked for exactly 120 with Limit Frame Rate
    // on, the system refreshed the picture at 30 Hz.
    const NSInteger screenFastest = self.window.screen.maximumFramesPerSecond;
    // The screen's own fastest, or at least the stream's rate before the screen is known; never
    // more than the screen goes
    const float fastest =
        screenFastest > 0 ? static_cast<float>(screenFastest) : std::max(rate, 120.0f);
    self->_refreshRateHint.preferredFrameRateRange =
        CAFrameRateRangeMake(std::min(60.0f, fastest), fastest, fastest);
  });
#endif
}

/// The display link's rate: the presentation rate times the ticks each frame is shown for.
- (NSInteger)tickRate {
  return std::clamp<NSInteger>(_presentationFrameRate.load(std::memory_order_relaxed) *
                                   _ticksPerFrame.load(std::memory_order_relaxed),
                               30, 240);
}

- (CNDisplayLinkThread *)startDisplayLink {
  // The first tick of a new link measures nothing, however soon after the last one stopped
  _lastTickTarget.store(0, std::memory_order_relaxed);
  const NSInteger rate = [self tickRate];
  CAMetalDisplayLink *link = [[CAMetalDisplayLink alloc] initWithMetalLayer:_metal];
  link.delegate = self;
  link.preferredFrameLatency = 1;
  link.preferredFrameRateRange = CAFrameRateRangeMake(rate, rate, rate);
  return [[CNDisplayLinkThread alloc] initWithLink:link];
}

- (void)setPresentationMode:(CNPresentationMode)mode {
#if !TARGET_OS_OSX
  if (mode == CNPresentationModeImmediate) {
    mode = CNPresentationModeSynced;
  }
#endif
  {
    const std::lock_guard lock(_lock);
    if (_presentationMode.load(std::memory_order_relaxed) == mode || _closed) {
      return;
    }
    _presentationMode.store(mode, std::memory_order_relaxed);
    _pending.set_paced(mode == CNPresentationModePaced);
  }
#if TARGET_OS_OSX
  _metal.displaySyncEnabled = mode != CNPresentationModeImmediate;
#endif
  [self updateRefreshRateHint];
  // The render queue is where nextDrawable is called, so attaching or removing the display link
  // there never overlaps a drawable request.
  dispatch_async(_renderQueue, ^{
    // Before attaching the display link and after removing it, so the count never changes under it
    [self matchDrawablesToMode];
    [self attachDisplayLinkIfPaced];
    [self matchDrawablesToMode];
  });
}

/// Frames drawn on arrival get a spare drawable. A drawable shown with V-Sync stays on
/// the screen until the next one replaces it at a refresh, and without V-Sync the system holds one
/// until its next refresh whenever it composites the window. With two, one on the screen and one
/// waiting for the refresh, a frame arriving meanwhile waits for a refresh to free one. On a 60 Hz
/// screen with V-Sync that wait added about 10 ms to every frame at 15 Mbit/s, and at 250 Mbit/s
/// up to half the frames were replaced while they waited. With a spare the wait went at 15 Mbit/s,
/// and at 250 Mbit/s frames still waited about as long but none were replaced. At 120 Hz a drawable
/// comes back soon enough for the spare to change nothing. Without V-Sync in a window the spare
/// costs time instead: the system shows the window's frames in order, so a spare lets a second
/// finished frame wait behind the first, and at 60 Hz every frame reached the screen about 25 ms
/// later, with none replaced on two. Full screen keeps it, since a 30 fps game's new pictures and
/// their repeats arrive close together and two then left frames waiting and replaced. An iPhone at
/// 60 Hz, which shows every frame with V-Sync, waited about 24 ms for a drawable with two and
/// showed only every other frame of a 60 fps stream; with a spare it showed every one, about 30 ms
/// sooner, and at 120 Hz the spare cost nothing. Paced to the display link one drawable is asked
/// for per refresh, so two do, and on an iPhone at 60 Hz a spare there added about a refresh. Only
/// on the render queue, where drawables are asked for, or before any are.
- (void)matchDrawablesToMode {
  NSUInteger drawables = 2;
  {
    const std::lock_guard lock(_lock);
    const auto mode = _presentationMode.load(std::memory_order_relaxed);
    // A window is only ever without V-Sync on the Mac
    const BOOL windowedWithoutSync =
        mode == CNPresentationModeImmediate && _windowed.load(std::memory_order_relaxed);
    if (mode != CNPresentationModePaced && _displayLink == nil && !windowedWithoutSync) {
      drawables = 3;
    }
  }
  if (_metal.maximumDrawableCount != drawables) {
    _metal.maximumDrawableCount = drawables;
  }
}

/// Starts or stops the display link to match the presentation mode. Runs on the render queue.
- (void)attachDisplayLinkIfPaced {
  CNDisplayLinkThread *stopping = nil;
  {
    const std::lock_guard lock(_lock);
    const BOOL paced = _presentationMode.load(std::memory_order_relaxed) == CNPresentationModePaced;
    if (_closed || paced == (_displayLink != nil)) {
      return;
    }
    if (paced) {
      _linkAttached = YES;
      _displayLink = [self startDisplayLink];
      return;
    }
    stopping = _displayLink;
    _displayLink = nil;
  }
  [stopping closeAndWait];
  {
    const std::lock_guard lock(_lock);
    _linkAttached = NO;
  }
  [self renderOnArrival];
}

- (CNPresentationMode)presentationMode {
  return static_cast<CNPresentationMode>(_presentationMode.load(std::memory_order_relaxed));
}

- (void)setPresentationFrameRate:(NSInteger)frameRate {
  // Streams are 30 or 60, and generated frames reach up to 240
  const NSInteger bounded = std::clamp<NSInteger>(frameRate, 30, 240);
  _presentationFrameRate.store(bounded, std::memory_order_relaxed);
  [self updateTickRate];
  [self updateRefreshRateHint];
}

- (NSInteger)ticksPerFrame {
  return _ticksPerFrame.load(std::memory_order_relaxed);
}

- (void)setTicksPerFrame:(NSInteger)ticks {
  _ticksPerFrame.store(std::clamp<NSInteger>(ticks, 1, 8), std::memory_order_relaxed);
  [self updateTickRate];
}

/// Sets the running display link to the tick rate.
- (void)updateTickRate {
  const NSInteger rate = [self tickRate];
  CNDisplayLinkThread *displayLink = nil;
  {
    const std::lock_guard lock(_lock);
    displayLink = _displayLink;
  }
  [displayLink performWithLink:^(CAMetalDisplayLink *link) {
    link.preferredFrameRateRange = CAFrameRateRangeMake(rate, rate, rate);
  }];
}

- (void)setWaitingFrames:(NSInteger)count {
  const std::lock_guard lock(_lock);
  _pending.set_capacity(count > 0 ? static_cast<std::size_t>(count) : 0);
}

- (NSInteger)presentationFrameRate {
  return _presentationFrameRate.load(std::memory_order_relaxed);
}

- (void)setVideoDiagnosticMode:(CNVideoDiagnosticMode)mode {
  const std::lock_guard lock(_lock);
  _videoDiagnosticMode = mode;
}

- (CNVideoDiagnosticMode)videoDiagnosticMode {
  const std::lock_guard lock(_lock);
  return _videoDiagnosticMode;
}

- (void)setPictureAdjustment:(CNPictureAdjustment)adjustment {
  if (!(adjustment.hdrReferenceWhite > 0)) {
    adjustment.hdrReferenceWhite = 203;
  }
  const std::lock_guard lock(_lock);
  _pictureAdjustment = adjustment;
}

- (CNPictureAdjustment)pictureAdjustment {
  const std::lock_guard lock(_lock);
  return _pictureAdjustment;
}

- (void)setLightMarkerShown:(BOOL)shown {
  const std::lock_guard lock(_lock);
  _markerShown = shown;
}

- (BOOL)lightMarkerShown {
  const std::lock_guard lock(_lock);
  return _markerShown;
}

- (CGPoint)lightMarker {
  const std::lock_guard lock(_lock);
  return _marker;
}

- (void)resetForNewStream {
  const std::lock_guard lock(_lock);
  _streamGeneration++;
  _measuredPeakNits = 0;
  _recentTonePeakCount = 0;
  _tonePeakSpanStart = 0;
  _tonePeakSpanTop = 0;
  _streamMastering = nil;
  _streamLight = nil;
}

- (void)setMeasuresLight:(BOOL)measures {
  const std::lock_guard lock(_lock);
  if (measures && !_measuresLight) {
    _light.reset(CFAbsoluteTimeGetCurrent());
  }
  _measuresLight = measures;
}

- (BOOL)measuresLight {
  const std::lock_guard lock(_lock);
  return _measuresLight;
}

- (void)setLightMarkerX:(double)x y:(double)y {
  const std::lock_guard lock(_lock);
  _marker = CGPointMake(std::clamp(x, 0.0, 1.0), std::clamp(y, 0.0, 1.0));
  _markerFollowsPointer = NO;
}

- (void)setLightMarkerAtWindowPoint:(CGPoint)point {
#if TARGET_OS_OSX
  NSPoint local = [self convertPoint:point fromView:nil];
#else
  CGPoint local = [self convertPoint:point fromView:nil];
#endif
  CGSize size = self.bounds.size;
  if (size.width <= 0 || size.height <= 0) {
    return;
  }
#if TARGET_OS_OSX
  double y = self.isFlipped ? local.y / size.height : 1 - local.y / size.height;
#else
  double y = local.y / size.height;
#endif
  [self setLightMarkerX:local.x / size.width y:y];
}

- (CGRect)lightMarkerRing {
  CGPoint marker;
  {
    const std::lock_guard lock(_lock);
    if (_videoDiagnosticMode != CNVideoDiagnosticModeHDRHeatmap ||
        !(_markerShown || _markerFollowsPointer)) {
      return CGRectNull;
    }
    marker = _marker;
  }
  CGSize size = self.bounds.size;
  if (!self.window || size.width <= 0 || size.height <= 0) {
    return CGRectNull;
  }
  // Scaled with the picture so the ring still reads once a phone shrinks it to its screen
  CGFloat radius = std::max(size.height / 54, 8.0);
#if TARGET_OS_OSX
  CGFloat y = self.isFlipped ? marker.y * size.height : (1 - marker.y) * size.height;
  NSPoint centre = [self convertPoint:NSMakePoint(marker.x * size.width, y) toView:nil];
  centre.y = NSHeight(self.window.contentView.bounds) - centre.y;
#else
  CGPoint centre = [self convertPoint:CGPointMake(marker.x * size.width, marker.y * size.height)
                               toView:nil];
#endif
  return CGRectMake(centre.x - radius, centre.y - radius, radius * 2, radius * 2);
}

- (BOOL)setStatisticsImage:(CGImageRef)image windowFrame:(CGRect)frame {
  id<MTLTexture> texture = nil;
  if (image && !CGRectIsEmpty(frame)) {
    {
      const std::lock_guard lock(_lock);
      texture = _statisticsTexture;
    }
    if (!texture || image != _statisticsImage.get()) {
      texture = [self statisticsTextureFrom:image];
      _statisticsImage =
          texture ? video::Owned<CGImageRef>::retaining(image) : video::Owned<CGImageRef>{};
    }
  } else {
    _statisticsImage = video::Owned<CGImageRef>{};
  }
  _statisticsWindowFrame = texture ? frame : CGRectNull;
  {
    const std::lock_guard lock(_lock);
    _statisticsTexture = texture;
  }
  const BOOL fits = [self placeStatisticsDeciding:YES];
  // Only frames drawn show them, so none drawn for a moment, as with the video off or stalled,
  // leaves them to show over the picture
  const double sinceDrawn = CACurrentMediaTime() - _lastDrawn.load(std::memory_order_relaxed);
  return texture && fits && sinceDrawn < 0.5;
}

/// Where the statistics show in the picture, from 0 to 1 with the origin at the top left, worked
/// out again whenever the view is laid out, since the same window frame lands elsewhere in a
/// picture that was resized or moved. Only drawn wholly inside the picture: past its edge, over
/// bars beside it, they would show away from where they are dragged, so they show over the picture.
/// A layout that finds they no longer fit keeps the last place until the next image decides, since
/// only then does the overlay learn it; returns whether they fit.
- (BOOL)placeStatisticsDeciding:(BOOL)deciding {
  CGRect rect = CGRectNull;
  const CGRect frame = _statisticsWindowFrame;
  const CGSize size = self.bounds.size;
  if (!CGRectIsNull(frame) && self.window && size.width > 0 && size.height > 0) {
#if TARGET_OS_OSX
    // AppKit's window coordinates start at the bottom left
    CGRect flipped = frame;
    flipped.origin.y = NSHeight(self.window.contentView.bounds) - CGRectGetMaxY(frame);
    const CGRect local = [self convertRect:flipped fromView:nil];
    const CGFloat top = self.isFlipped ? local.origin.y : size.height - CGRectGetMaxY(local);
#else
    const CGRect local = [self convertRect:frame fromView:nil];
    const CGFloat top = local.origin.y;
#endif
    const CGFloat width = local.size.width / size.width;
    const CGFloat height = local.size.height / size.height;
    const CGRect placed = CGRectMake(local.origin.x / size.width, top / size.height, width, height);
    // Half a point of slack, so a panel laid out against the picture's edge still fits
    const CGRect picture =
        CGRectInset(CGRectMake(0, 0, 1, 1), -0.5 / size.width, -0.5 / size.height);
    if (CGRectContainsRect(picture, placed)) {
      rect = placed;
    }
  }
  const std::lock_guard lock(_lock);
  if (!_statisticsTexture) {
    _statisticsRect = CGRectNull;
  } else if (deciding || !CGRectIsNull(rect)) {
    _statisticsRect = rect;
  }
  return !CGRectIsNull(rect) && _statisticsTexture;
}

/// The image as a texture the blend reads in linear light: drawn into 8-bit sRGB with its alpha
/// premultiplied, which an sRGB texture format turns linear when sampled.
- (nullable id<MTLTexture>)statisticsTextureFrom:(CGImageRef)image {
  const std::size_t width = CGImageGetWidth(image);
  const std::size_t height = CGImageGetHeight(image);
  if (!_statisticsPipeline || width == 0 || height == 0 || width > 8192 || height > 8192) {
    return nil;
  }
  MTLTextureDescriptor *descriptor =
      [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
                                                         width:width
                                                        height:height
                                                     mipmapped:NO];
  descriptor.usage = MTLTextureUsageShaderRead;
  id<MTLTexture> texture = [_device newTextureWithDescriptor:descriptor];
  const auto space =
      video::Owned<CGColorSpaceRef>::adopting(CGColorSpaceCreateWithName(kCGColorSpaceSRGB));
  const std::size_t row = width * 4;
  std::vector<std::uint8_t> pixels(row * height);
  const auto context = video::Owned<CGContextRef>::adopting(
      CGBitmapContextCreate(pixels.data(), width, height, 8, row, space.get(),
                            kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
  if (!texture || !context) {
    return nil;
  }
  CGContextDrawImage(context.get(), CGRectMake(0, 0, width, height), image);
  [texture replaceRegion:MTLRegionMake2D(0, 0, width, height)
             mipmapLevel:0
               withBytes:pixels.data()
             bytesPerRow:row];
  return texture;
}

- (void)setStatisticsOverPicture:(BOOL)over {
  _statisticsOverPicture.store(over, std::memory_order_relaxed);
}

- (BOOL)statisticsOverPicture {
  return _statisticsOverPicture.load(std::memory_order_relaxed);
}

/// Draws the statistics over the finished picture, on the GPU after everything else.
- (void)encodeStatisticsInto:(id<MTLTexture>)output command:(id<MTLCommandBuffer>)command {
  id<MTLTexture> texture;
  CGRect rect;
  {
    const std::lock_guard lock(_lock);
    texture = _statisticsTexture;
    rect = _statisticsRect;
  }
  if (!texture || CGRectIsNull(rect)) {
    return;
  }
  const double width = output.width;
  const double height = output.height;
  const double left = std::clamp(rect.origin.x * width, 0.0, width);
  const double top = std::clamp(rect.origin.y * height, 0.0, height);
  const double right = std::clamp(CGRectGetMaxX(rect) * width, 0.0, width);
  const double bottom = std::clamp(CGRectGetMaxY(rect) * height, 0.0, height);
  if (right - left < 1 || bottom - top < 1) {
    return;
  }
  struct {
    float origin[2];
    float size[2];
    std::uint32_t first[2];
  } place = {
      {static_cast<float>(rect.origin.x * width), static_cast<float>(rect.origin.y * height)},
      {static_cast<float>(rect.size.width * width), static_cast<float>(rect.size.height * height)},
      {static_cast<std::uint32_t>(left), static_cast<std::uint32_t>(top)}};
  id<MTLComputeCommandEncoder> blend = [command computeCommandEncoder];
  [blend setComputePipelineState:_statisticsPipeline];
  [blend setTexture:texture atIndex:0];
  [blend setTexture:output atIndex:1];
  [blend setBytes:&place length:sizeof place atIndex:0];
  [blend dispatchThreads:MTLSizeMake(static_cast<NSUInteger>(right - std::floor(left)),
                                     static_cast<NSUInteger>(bottom - std::floor(top)), 1)
      threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
  [blend endEncoding];
}

#if TARGET_OS_OSX
- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  self.window.acceptsMouseMovedEvents = YES;
  [self noteWindowed];
  // The last layout of a change to or from full screen can come before the window's style says so
  NSNotificationCenter *centre = NSNotificationCenter.defaultCenter;
  if (_fullScreenEntered) {
    [centre removeObserver:_fullScreenEntered];
    [centre removeObserver:_fullScreenExited];
    _fullScreenEntered = nil;
    _fullScreenExited = nil;
  }
  if (_screenParametersChanged) {
    [centre removeObserver:_screenParametersChanged];
    [centre removeObserver:_windowScreenChanged];
    _screenParametersChanged = nil;
    _windowScreenChanged = nil;
  }
  if (!self.window) {
    return;
  }
  __weak CNVideoSurface *weakSelf = self;
  // The headroom changes with brightness, other HDR content and the screen the window is on
  void (^headroom)(NSNotification *) = ^(NSNotification *) {
    [weakSelf refreshScreenHeadroom];
  };
  _screenParametersChanged =
      [centre addObserverForName:NSApplicationDidChangeScreenParametersNotification
                          object:nil
                           queue:NSOperationQueue.mainQueue
                      usingBlock:headroom];
  _windowScreenChanged = [centre addObserverForName:NSWindowDidChangeScreenNotification
                                             object:self.window
                                              queue:NSOperationQueue.mainQueue
                                         usingBlock:headroom];
  [self refreshScreenHeadroom];
  void (^note)(NSNotification *) = ^(NSNotification *) {
    [weakSelf noteWindowed];
  };
  _fullScreenEntered = [centre addObserverForName:NSWindowDidEnterFullScreenNotification
                                           object:self.window
                                            queue:NSOperationQueue.mainQueue
                                       usingBlock:note];
  _fullScreenExited = [centre addObserverForName:NSWindowDidExitFullScreenNotification
                                          object:self.window
                                           queue:NSOperationQueue.mainQueue
                                      usingBlock:note];
}

- (void)noteWindowed {
  NSWindow *window = self.window;
  const bool windowed = window && (window.styleMask & NSWindowStyleMaskFullScreen) == 0;
  if (_windowed.exchange(windowed, std::memory_order_relaxed) != windowed) {
    // Without V-Sync a window gets one drawable fewer than full screen
    dispatch_async(_renderQueue, ^{
      [self matchDrawablesToMode];
    });
  }
}

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_markerTracking) {
    [self removeTrackingArea:_markerTracking];
  }
  _markerTracking =
      [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                   options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                                           NSTrackingActiveAlways | NSTrackingInVisibleRect
                                     owner:self
                                  userInfo:nil];
  [self addTrackingArea:_markerTracking];
}

- (void)mouseMoved:(NSEvent *)event {
  [super mouseMoved:event];
  NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
  NSSize size = self.bounds.size;
  if (size.width <= 0 || size.height <= 0) {
    return;
  }
  double x = std::clamp(point.x / size.width, 0.0, 1.0);
  double y =
      std::clamp(self.isFlipped ? point.y / size.height : 1 - point.y / size.height, 0.0, 1.0);
  const std::lock_guard lock(_lock);
  _marker = CGPointMake(x, y);
  _markerFollowsPointer = YES;
}

- (void)mouseExited:(NSEvent *)event {
  [super mouseExited:event];
  const std::lock_guard lock(_lock);
  _marker = CGPointMake(0.5, 0.5);
  _markerFollowsPointer = NO;
}
#endif

- (void)notePresented {
  BOOL first = NO;
  {
    const std::lock_guard lock(_lock);
    first = !_didPresent && !_closed;
    _didPresent = YES;
  }
  if (first) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (self.firstFramePresentedHandler) {
        self.firstFramePresentedHandler();
      }
    });
  }
}

- (void)presentWithoutVideo {
  [self notePresented];
}

- (void)encodeFSRCNNFromLuma:(id<MTLTexture>)luma
                      chroma:(id<MTLTexture>)chroma
                      output:(id<MTLTexture>)output
                      config:(const video::ColourConfig &)config
                     command:(id<MTLCommandBuffer>)command {
  MPSImage *input = [[MPSImage alloc] initWithTexture:luma featureChannels:1];
  MPSImage *subconv = [_fsrcnnGraph encodeToCommandBuffer:command
                                             sourceImages:@[ input ]
                                             sourceStates:nil
                                       intermediateImages:nil
                                        destinationStates:nil];
  id<MTLComputeCommandEncoder> encoder = [command computeCommandEncoder];
  [encoder setComputePipelineState:_fsrcnnColourPipeline];
  [encoder setBytes:&config length:sizeof config atIndex:0];
  [encoder setTexture:subconv.texture atIndex:0];
  [encoder setTexture:chroma atIndex:1];
  [encoder setTexture:luma atIndex:3];
  [encoder setTexture:output atIndex:2];
  [encoder dispatchThreads:MTLSizeMake(output.width, output.height, 1)
      threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
  [encoder endEncoding];
}

- (std::optional<std::size_t>)encodeLightLevelsFromLuma:(id<MTLTexture>)luma
                                                 chroma:(id<MTLTexture>)chroma
                                                 config:(const video::ColourConfig &)config
                                                command:(id<MTLCommandBuffer>)command {
  if (!_lightPipeline) {
    return std::nullopt;
  }
  std::size_t slot = 0;
  {
    const std::lock_guard lock(_lock);
    slot = _lightBufferIndex % video::lightBufferCount;
    if (_lightBufferBusy[slot]) {
      return std::nullopt;
    }
    _lightBufferBusy[slot] = true;
    _lightGeneration[slot] = _streamGeneration;
    _lightHeadroom[slot] = config.headroom;
    _lightBufferIndex++;
  }
  if (!_lightBuffers[slot]) {
    _lightBuffers[slot] = [_device newBufferWithLength:sizeof(video::LightSample)
                                               options:MTLResourceStorageModeShared];
  }
  id<MTLBuffer> levels = _lightBuffers[slot];
  if (!levels) {
    const std::lock_guard lock(_lock);
    _lightBufferBusy[slot] = false;
    return std::nullopt;
  }
  *static_cast<video::LightSample *>(levels.contents) = video::LightSample{};
  const auto step = static_cast<std::uint32_t>(
      std::max(1.0, std::ceil(std::sqrt(static_cast<double>(luma.width * luma.height) /
                                        video::lightSampleBudget))));
  id<MTLComputeCommandEncoder> encoder = [command computeCommandEncoder];
  [encoder setComputePipelineState:_lightPipeline];
  [encoder setBytes:&config length:sizeof config atIndex:0];
  [encoder setBuffer:levels offset:0 atIndex:1];
  [encoder setBytes:&step length:sizeof step atIndex:2];
  [encoder setTexture:luma atIndex:0];
  [encoder setTexture:chroma atIndex:1];
  [encoder dispatchThreads:MTLSizeMake((luma.width + step - 1) / step,
                                       (luma.height + step - 1) / step, 1)
      threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
  [encoder endEncoding];
  return slot;
}

- (BOOL)prepareSpatialScalerWithInputWidth:(NSUInteger)inputWidth
                               inputHeight:(NSUInteger)inputHeight
                               outputWidth:(NSUInteger)outputWidth
                              outputHeight:(NSUInteger)outputHeight
                                       hdr:(BOOL)hdr {
#if !CN_METALFX
  return NO;
#else
  if (_spatialScaler && _spatialInputWidth == inputWidth && _spatialInputHeight == inputHeight &&
      _spatialOutputWidth == outputWidth && _spatialOutputHeight == outputHeight &&
      _spatialHDR == hdr) {
    return YES;
  }
  if (![MTLFXSpatialScalerDescriptor supportsDevice:_device]) {
    return NO;
  }
  MTLFXSpatialScalerDescriptor *descriptor = [MTLFXSpatialScalerDescriptor new];
  descriptor.colorTextureFormat = MTLPixelFormatRGBA16Float;
  descriptor.outputTextureFormat = MTLPixelFormatRGBA16Float;
  descriptor.inputWidth = inputWidth;
  descriptor.inputHeight = inputHeight;
  descriptor.outputWidth = outputWidth;
  descriptor.outputHeight = outputHeight;
  descriptor.colorProcessingMode =
      hdr ? MTLFXSpatialScalerColorProcessingModeHDR : MTLFXSpatialScalerColorProcessingModeLinear;
  id<MTLFXSpatialScaler> scaler = [descriptor newSpatialScalerWithDevice:_device];
  if (!scaler) {
    return NO;
  }
  MTLTextureDescriptor *texture =
      [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
                                                         width:inputWidth
                                                        height:inputHeight
                                                     mipmapped:NO];
  texture.storageMode = MTLStorageModePrivate;
  texture.usage = MTLTextureUsageShaderWrite | scaler.colorTextureUsage;
  id<MTLTexture> input = [_device newTextureWithDescriptor:texture];
  if (!input) {
    return NO;
  }
  _spatialScaler = scaler;
  _spatialInput = input;
  _spatialInputWidth = inputWidth;
  _spatialInputHeight = inputHeight;
  _spatialOutputWidth = outputWidth;
  _spatialOutputHeight = outputHeight;
  _spatialHDR = hdr;
  return YES;
#endif
}

#if TARGET_OS_OSX
- (void)layout {
  [super layout];
  [self noteWindowed];
  CGFloat scale = self.window.backingScaleFactor ?: 1;
#else
- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat scale = self.window.screen.nativeScale ?: self.contentScaleFactor;
#endif
  _metal.contentsScale = scale;
  if (self.targetOutputHeight > 0) {
    _metal.drawableSize = CGSizeMake(self.targetOutputHeight * 16 / 9, self.targetOutputHeight);
  } else {
    _metal.drawableSize = CGSizeMake(std::max<CGFloat>(1, self.bounds.size.width * scale),
                                     std::max<CGFloat>(1, self.bounds.size.height * scale));
  }
  [self placeStatisticsDeciding:NO];
}

- (void)offer:(CVPixelBufferRef)surface generated:(BOOL)generated {
  [self offer:surface generated:generated motion:0];
}

- (void)offer:(CVPixelBufferRef)surface generated:(BOOL)generated motion:(CFTimeInterval)motion {
  [self offer:surface generated:generated motion:motion repeated:NO];
}

- (void)offer:(CVPixelBufferRef)surface
    generated:(BOOL)generated
       motion:(CFTimeInterval)motion
     repeated:(BOOL)repeated {
  video::PixelBuffer retained = video::PixelBuffer::retaining(surface);
  video::PendingFrames::Offer outcome = video::PendingFrames::Offer::queued;
  {
    const std::lock_guard lock(_lock);
    if (_closed) {
      return;
    }
    outcome =
        _pending.offer(std::move(retained), generated, CACurrentMediaTime(), motion, repeated);
  }
  switch (outcome) {
    case video::PendingFrames::Offer::queued:
      break;
    case video::PendingFrames::Offer::generated_refused:
    case video::PendingFrames::Offer::generated_replaced:
      _generatedDrops.fetch_add(1, std::memory_order_relaxed);
      break;
    case video::PendingFrames::Offer::decoded_replaced:
      _replacedFrames.fetch_add(1, std::memory_order_relaxed);
      break;
  }
  [self renderOnArrival];
}

/// Outside paced presentation, draws the oldest waiting frame now unless one is still being drawn,
/// whose completion calls this again.
- (void)renderOnArrival {
  if (_presentationMode.load(std::memory_order_relaxed) == CNPresentationModePaced) {
    return;
  }
  {
    const std::lock_guard lock(_lock);
    if (_closed || _rendering || _pending.empty() ||
        _presentationMode.load(std::memory_order_relaxed) == CNPresentationModePaced) {
      return;
    }
    _rendering = YES;
  }
  const CFTimeInterval arrived = CACurrentMediaTime();
  dispatch_async(_renderQueue, ^{
    BOOL attached = NO;
    {
      const std::lock_guard lock(self->_lock);
      attached = self->_linkAttached;
      if (attached) {
        self->_rendering = NO;
      }
    }
    if (attached) {
      // The display link draws instead, or hands back the layer and calls this again.
      return;
    }
    id<CAMetalDrawable> drawable = [self->_metal nextDrawable];
    [self renderDrawable:drawable ticked:arrived target:0];
  });
}

- (void)metalDisplayLink:(CAMetalDisplayLink *)link needsUpdate:(CAMetalDisplayLinkUpdate *)update {
  // Ticks and the time between them count, so the health line can tell the rate the link really
  // delivers against the one asked for: the system can hold the screen below it, and the link skips
  // ticks while no drawable is free. A gap of a quarter second or more means the link was stopped
  // or the app away, which says nothing of the rate
  const CFTimeInterval tickTarget = update.targetPresentationTimestamp;
  const CFTimeInterval last = _lastTickTarget.exchange(tickTarget, std::memory_order_relaxed);
  const CFTimeInterval gap = tickTarget - last;
  if (last > 0 && gap > 0 && gap < 0.25) {
    const auto microseconds = static_cast<NSUInteger>(gap * 1e6);
    _refreshTicks.fetch_add(1, std::memory_order_relaxed);
    _refreshTickMicroseconds.fetch_add(microseconds, std::memory_order_relaxed);
    // Weighted by how long each tick lasted, so a change of rate within a window averages by time
    _requestedTickRates.fetch_add(static_cast<NSUInteger>([self tickRate]) * microseconds,
                                  std::memory_order_relaxed);
  }
  BOOL idle = NO;
  BOOL missed = NO;
  BOOL render = NO;
  {
    const std::lock_guard lock(_lock);
    // A frame is due once the one before has been shown for a frame's time, judged by when each
    // tick reaches the screen rather than by counting ticks, which the system can deliver slower
    // than asked for. Half a tick is allowed for. A frame that comes late is shown at the first
    // tick it is there for, and the next is due a frame's time after it
    const double interval = 1.0 / static_cast<double>(std::max<NSInteger>(
                                      _presentationFrameRate.load(std::memory_order_relaxed), 1));
    const double ticks =
        static_cast<double>(std::max<NSInteger>(_ticksPerFrame.load(std::memory_order_relaxed), 1));
    if (update.targetPresentationTimestamp - _lastFrameTarget < interval * (1.0 - 0.5 / ticks)) {
      return;
    }
    idle = !_closed && _pending.empty() && _didPresent;
    if (!_closed && !_pending.empty()) {
      missed = _rendering;
      render = !_rendering;
    }
    if (render) {
      _rendering = YES;
      _lastFrameTarget = update.targetPresentationTimestamp;
    }
  }
  if (idle) {
    _idleTicks.fetch_add(1, std::memory_order_relaxed);
  }
  if (missed) {
    _deadlineMisses.fetch_add(1, std::memory_order_relaxed);
  }
  if (!render) {
    return;
  }
  id<CAMetalDrawable> drawable = update.drawable;
  const CFTimeInterval ticked = CACurrentMediaTime();
  const CFTimeInterval target = update.targetPresentationTimestamp;
  dispatch_async(_renderQueue, ^{
    [self renderDrawable:drawable ticked:ticked target:target];
  });
}

- (void)finishRender {
  {
    const std::lock_guard lock(_lock);
    _rendering = NO;
  }
  [self renderOnArrival];
}

/// Passes the motion a frame that was never shown was the first to show on to the next frame
/// offered.
/// Dropped by the system, the motion a drawable was the first to show is first shown by the next
/// frame drawn after it that reaches the screen. Reports can come in any order, so the marks walk
/// forward past drawables already reported dropped, wait at one not reported yet, and give a
/// sample straight away at one already reported shown.
- (void)passDroppedMotion:(video::FrameStages &)stages {
  const std::uint64_t frame = stages.rendered;
  if (frame == 0) {
    return;
  }
  std::array<double, video::MotionMarks::capacity> late{};
  std::size_t lateCount = 0;
  std::uint64_t madeNew = 0;
  {
    const std::lock_guard lock(_motionLock);
    const auto entry = [&](std::uint64_t number) -> ReportedFrame & {
      ReportedFrame &found = _reportedFrames[number % _reportedFrames.size()];
      if (found.number != number) {
        found = ReportedFrame{number, 0, 0, {}, false};
      }
      return found;
    };
    ReportedFrame &reported = entry(frame);
    if (stages.presented > 0) {
      reported.state = 2;
      reported.presented = stages.presented;
      stages.motion.add(reported.waiting);
      stages.repeated = stages.repeated && !reported.change;
      reported.waiting = {};
      reported.change = false;
    } else {
      reported.state = 1;
      video::MotionMarks marks = stages.motion;
      marks.add(reported.waiting);
      // A new picture it held is first shown by the next frame shown, as its motion is
      const bool change = !stages.repeated || reported.change;
      reported.waiting = {};
      reported.change = false;
      for (std::uint64_t next = frame + 1; (!marks.empty() || change) && next <= frame + 63;
           ++next) {
        ReportedFrame &after = entry(next);
        if (after.state == 1) {
          continue;
        }
        if (after.state == 2) {
          // Already noted, as frames can be reported out of order
          for (const double mark : marks) {
            late[lateCount++] = after.presented - mark;
          }
          // Its stages may be noted already or only later; the timing takes the mark either way
          madeNew = change ? next : 0;
        } else {
          after.waiting.add(marks);
          after.change = after.change || change;
        }
        break;
      }
    }
  }
  if (lateCount > 0 || madeNew > 0) {
    const std::lock_guard lock(_lock);
    for (std::size_t index = 0; index < lateCount; ++index) {
      _presentTiming.note_motion(late[index]);
    }
    _presentTiming.mark_new(madeNew);
  }
}

- (void)carryUnshown:(const video::FrameStages &)stages {
  if (stages.motion.empty() && stages.repeated) {
    return;
  }
  const std::lock_guard lock(_lock);
  _pending.carry(stages.motion, stages.repeated);
}

- (void)countRejected {
  _rejected.fetch_add(1, std::memory_order_relaxed);
}

- (void)renderDrawable:(id<CAMetalDrawable>)drawable
                ticked:(CFTimeInterval)ticked
                target:(CFTimeInterval)target {
  @autoreleasepool {
    const CFTimeInterval started = CACurrentMediaTime();
    std::optional<video::PendingFrames::Taken> taken;
    BOOL closed = NO;
    {
      const std::lock_guard lock(_lock);
      taken = _pending.take(started);
      closed = _closed;
    }
    if (!taken || closed) {
      [self finishRender];
      return;
    }
    if (taken->skipped > 0) {
      _replacedFrames.fetch_add(taken->skipped, std::memory_order_relaxed);
    }
    if (!drawable) {
      _noDrawable.fetch_add(1, std::memory_order_relaxed);
    }
    os_signpost_id_t signpost = os_signpost_id_generate(_signposts);
    os_signpost_interval_begin(_signposts, signpost, "Encode");
    auto stages = std::make_shared<video::FrameStages>();
    stages->offered = taken->offered;
    stages->motion = taken->motion;
    stages->generated = taken->generated;
    stages->repeated = taken->repeated;
    stages->ticked = ticked;
    stages->target = target;
    stages->started = started;
    [self render:std::move(taken->surface) stages:stages into:drawable];
    os_signpost_interval_end(_signposts, signpost, "Encode");
  }
}

- (void)render:(video::PixelBuffer)owned
        stages:(std::shared_ptr<video::FrameStages>)stages
          into:(id<CAMetalDrawable>)drawable {
  auto parts = std::make_shared<std::atomic<int>>(0);
  CVPixelBufferRef surface = owned.get();
  OSType pixel = CVPixelBufferGetPixelFormatType(surface);
  BOOL ten = pixel == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange ||
             pixel == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;
  video::MetalTexture y;
  video::MetalTexture uv;
  BOOL valid =
      drawable && CVPixelBufferGetIOSurface(surface) && CVPixelBufferGetPlaneCount(surface) == 2;
  if (valid) {
    valid = CVMetalTextureCacheCreateTextureFromImage(
                nullptr, _cache.get(), surface, nullptr,
                ten ? MTLPixelFormatR16Unorm : MTLPixelFormatR8Unorm,
                CVPixelBufferGetWidthOfPlane(surface, 0), CVPixelBufferGetHeightOfPlane(surface, 0),
                0, y.out()) == kCVReturnSuccess;
  }
  if (valid) {
    valid = CVMetalTextureCacheCreateTextureFromImage(
                nullptr, _cache.get(), surface, nullptr,
                ten ? MTLPixelFormatRG16Unorm : MTLPixelFormatRG8Unorm,
                CVPixelBufferGetWidthOfPlane(surface, 1), CVPixelBufferGetHeightOfPlane(surface, 1),
                1, uv.out()) == kCVReturnSuccess;
  }
  if (!valid) {
    [self countRejected];
    [self carryUnshown:*stages];
    [self finishRender];
    return;
  }
  id<MTLTexture> yt = CVMetalTextureGetTexture(y.get());
  id<MTLTexture> uvt = CVMetalTextureGetTexture(uv.get());
  if (yt.iosurface != CVPixelBufferGetIOSurface(surface) ||
      uvt.iosurface != CVPixelBufferGetIOSurface(surface)) {
    [self countRejected];
    [self carryUnshown:*stages];
    [self finishRender];
    return;
  }
  [self readColourOf:surface pixel:pixel];
  // Every frame, as metadata can come with a later frame and the measured peak rises
  [self applyToneMappingFor:_colourPQ];
  BOOL bt2020 = _colourBT2020;
  BOOL pq = _colourPQ;
  if (_layerHDR != pq) {
    _layerHDR = pq;
    {
      const std::lock_guard lock(_lock);
      _light.reset(CFAbsoluteTimeGetCurrent());
      _measuredPeakNits = 0;
      _recentTonePeakCount = 0;
      _tonePeakSpanStart = 0;
      _tonePeakSpanTop = 0;
      _measuresPeak = pq;
      _streamGeneration++;
    }
    CAMetalLayer *metal = _metal;
    dispatch_async(dispatch_get_main_queue(), ^{
      metal.wantsExtendedDynamicRangeContent = pq;
    });
  }
  CNVideoDiagnosticMode diagnosticMode = CNVideoDiagnosticModeOff;
  CNPictureAdjustment adjustment{};
  std::uint32_t frame = 0;
  double headroom = 0;
  double contentPeak = 0;
  CGPoint marker = CGPointMake(-1, 0);
  BOOL measuresLight = NO;
  {
    const std::lock_guard lock(_lock);
    diagnosticMode = _videoDiagnosticMode;
    adjustment = _pictureAdjustment;
    frame = _frameCounter++;
    headroom = _screenHeadroom;
    contentPeak = _contentPeakNits / adjustment.hdrReferenceWhite;
    if (_markerShown || _markerFollowsPointer) {
      marker = _marker;
    } else {
      marker.y = _marker.y;
    }
    measuresLight = _measuresLight;
  }
  // Besides the notifications, as not every change of brightness posts one
  if (pq && frame % 10 == 0) {
    [self refreshScreenHeadroom];
  }
  BOOL toneMap = pq;
  BOOL adjust = adjustment.brightness != 0 || adjustment.contrast != 1 ||
                adjustment.saturation != 1 || adjustment.gamma != 1;
  const video::ColourConfig config{
      .tenBit = ten,
      .fullRange = pixel == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
                   pixel == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
      .bt2020 = bt2020,
      .pq = pq,
      .toneMap = toneMap,
      .diagnosticMode = static_cast<std::uint32_t>(diagnosticMode),
      .referenceWhiteNits = adjustment.hdrReferenceWhite,
      .adjust = adjust,
      .brightness = adjustment.brightness,
      .contrast = adjustment.contrast,
      .saturation = adjustment.saturation,
      .gamma = adjustment.gamma,
      .deband = adjustment.deband,
      .frame = frame,
      .headroom = static_cast<float>(headroom),
      .contentPeak = static_cast<float>(contentPeak),
      .markerX = static_cast<float>(marker.x),
      .markerY = static_cast<float>(marker.y),
  };
  NSUInteger sourceWidth = CVPixelBufferGetWidthOfPlane(surface, 0);
  NSUInteger sourceHeight = CVPixelBufferGetHeightOfPlane(surface, 0);
  NSUInteger outputWidth = drawable.texture.width;
  NSUInteger outputHeight = drawable.texture.height;
  BOOL fsrcnnAllowed = NO;
  {
    const std::lock_guard lock(_lock);
    _sourceWidth = sourceWidth;
    _sourceHeight = sourceHeight;
    _outputWidth = outputWidth;
    _outputHeight = outputHeight;
    _inputTenBit = ten;
    _inputPQ = pq;
    _inputBT2020 = bt2020;
    fsrcnnAllowed = _fsrcnnAllowed;
  }
  BOOL upscale = outputWidth > sourceWidth && outputHeight > sourceHeight;
  BOOL exactDouble = outputWidth == sourceWidth * 2 && outputHeight == sourceHeight * 2;
  BOOL useFSRCNN = self.videoUpscaler == CNVideoUpscalerAdvancedSpatial && exactDouble &&
                   _fsrcnnGraph != nil && fsrcnnAllowed;
  if (useFSRCNN) {
    const std::lock_guard lock(_lock);
    _usedFSRCNN = YES;
  }
  BOOL useSpatial = NO;
  BOOL spatialRequested = self.videoUpscaler != CNVideoUpscalerDisabled;
  if (upscale && spatialRequested && !useFSRCNN) {
    useSpatial = [self prepareSpatialScalerWithInputWidth:sourceWidth
                                              inputHeight:sourceHeight
                                              outputWidth:outputWidth
                                             outputHeight:outputHeight
                                                      hdr:pq];
  }
  id<MTLTexture> finalOutput = drawable.texture;
  id<MTLTexture> conversionOutput = useSpatial ? _spatialInput : finalOutput;
  id<MTLCommandBuffer> command = [_queue commandBuffer];
  if (useFSRCNN) {
    [self encodeFSRCNNFromLuma:yt chroma:uvt output:finalOutput config:config command:command];
  } else {
    id<MTLComputeCommandEncoder> encoder = [command computeCommandEncoder];
    [encoder setComputePipelineState:useSpatial ? _nativePipeline : _pipeline];
    [encoder setBytes:&config length:sizeof config atIndex:0];
    [encoder setTexture:yt atIndex:0];
    [encoder setTexture:uvt atIndex:1];
    [encoder setTexture:conversionOutput atIndex:2];
    [encoder dispatchThreads:MTLSizeMake(conversionOutput.width, conversionOutput.height, 1)
        threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
    [encoder endEncoding];
  }
  std::optional<std::size_t> lightSlot;
  id<MTLCommandBuffer> lightCommand = nil;
  // Its own references to the picture, taken now, before either command buffer can finish and let
  // go of the frame's
  video::PixelBuffer lightSurface;
  video::MetalTexture lightLuma;
  video::MetalTexture lightChroma;
  // HDR streams are always measured, for the peak tone mapping follows without metadata. In a
  // command buffer of its own, committed after the frame's, so the frame never waits for it to
  // reach the screen
  if ((measuresLight || pq) && frame % video::lightLevelInterval == 0) {
    lightCommand = [_queue commandBuffer];
    if (lightCommand) {
      lightSlot = [self encodeLightLevelsFromLuma:yt chroma:uvt config:config command:lightCommand];
    }
    if (lightSlot) {
      lightSurface = owned;
      lightLuma = y;
      lightChroma = uv;
    } else {
      lightCommand = nil;
    }
  }
#if CN_METALFX
  if (useSpatial && !useFSRCNN) {
    _spatialScaler.colorTexture = _spatialInput;
    _spatialScaler.inputContentWidth = sourceWidth;
    _spatialScaler.inputContentHeight = sourceHeight;
    _spatialScaler.outputTexture = finalOutput;
    [_spatialScaler encodeToCommandBuffer:command];
    if (toneMap) {
      float limit = static_cast<float>(headroom);
      id<MTLComputeCommandEncoder> clamp = [command computeCommandEncoder];
      [clamp setComputePipelineState:_clampPipeline];
      [clamp setTexture:finalOutput atIndex:0];
      [clamp setBytes:&limit length:sizeof limit atIndex:0];
      [clamp dispatchThreads:MTLSizeMake(finalOutput.width, finalOutput.height, 1)
          threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
      [clamp endEncoding];
    }
  }
#endif
  [self encodeStatisticsInto:finalOutput command:command];
  _lastDrawn.store(CACurrentMediaTime(), std::memory_order_relaxed);
#if TARGET_OS_SIMULATOR
  [command addScheduledHandler:^(id<MTLCommandBuffer> scheduled) {
    [self notePresented];
  }];
#else
  // Numbered once it is sure to reach a presented handler, so a frame rejected before this leaves
  // no gap between a dropped drawable and the next one shown
  stages->rendered = ++_renderedFrames;
  [drawable addPresentedHandler:^(id<MTLDrawable> presented) {
    [self notePresented];
    stages->presented = presented.presentedTime;
    [self passDroppedMotion:*stages];
    if (parts->fetch_add(1) == 1) {
      [self noteStages:*stages];
    }
  }];
#endif
  [command presentDrawable:drawable];
  _submitted.fetch_add(1, std::memory_order_relaxed);
  __block video::PixelBuffer heldSurface = std::move(owned);
  __block video::MetalTexture heldLuma = std::move(y);
  __block video::MetalTexture heldChroma = std::move(uv);
  os_log_t signposts = _signposts;
  os_signpost_id_t gpu = os_signpost_id_generate(signposts);
  os_signpost_interval_begin(signposts, gpu, "GPU");
  [command addCompletedHandler:^(id<MTLCommandBuffer> finished) {
    os_signpost_interval_end(signposts, gpu, "GPU");
    stages->gpu_start = finished.GPUStartTime;
    stages->gpu_end = finished.GPUEndTime;
    if (parts->fetch_add(1) == 1) {
      [self noteStages:*stages];
    }
    [self completed:finished fsrcnn:useFSRCNN];
    heldSurface = video::PixelBuffer{};
    heldLuma = video::MetalTexture{};
    heldChroma = video::MetalTexture{};
    [self finishRender];
  }];
  stages->committed = CACurrentMediaTime();
  [command commit];
  if (lightCommand) {
    __block video::PixelBuffer measuredSurface = std::move(lightSurface);
    __block video::MetalTexture measuredLuma = std::move(lightLuma);
    __block video::MetalTexture measuredChroma = std::move(lightChroma);
    const std::size_t slot = *lightSlot;
    [lightCommand addCompletedHandler:^(id<MTLCommandBuffer> finished) {
      [self measured:finished lightSlot:slot];
      measuredSurface = video::PixelBuffer{};
      measuredLuma = video::MetalTexture{};
      measuredChroma = video::MetalTexture{};
    }];
    [lightCommand commit];
  }
}

- (void)completed:(id<MTLCommandBuffer>)finished fsrcnn:(BOOL)useFSRCNN {
  if (finished.status == MTLCommandBufferStatusCompleted) {
    _completed.fetch_add(1, std::memory_order_relaxed);
  }
  const std::lock_guard lock(_lock);
  if (finished.status != MTLCommandBufferStatusCompleted) {
    _gpuError = finished.error.code;
    return;
  }
  if (finished.GPUEndTime > finished.GPUStartTime) {
    double elapsed = (finished.GPUEndTime - finished.GPUStartTime) * 1000;
    _gpuMilliseconds = _gpuMilliseconds == 0 ? elapsed : _gpuMilliseconds * 0.9 + elapsed * 0.1;
  }
  if (useFSRCNN && finished.GPUEndTime > finished.GPUStartTime &&
      finished.GPUEndTime - finished.GPUStartTime > 0.008) {
    _fsrcnnAllowed = NO;
    _fsrcnnBudgetFallback = YES;
  }
}

/// Takes in a finished light measurement, for the statistics and the peak tone mapping follows.
- (void)measured:(id<MTLCommandBuffer>)finished lightSlot:(std::size_t)lightSlot {
  const std::lock_guard lock(_lock);
  _lightBufferBusy[lightSlot] = false;
  if (finished.status != MTLCommandBufferStatusCompleted) {
    return;
  }
  {
    const auto &sample =
        *static_cast<const video::LightSample *>(_lightBuffers[lightSlot].contents);
    if (_measuresLight) {
      _light.note(sample, _lightHeadroom[lightSlot]);
    }
    if (_measuresPeak && sample.samples > 0 && _lightGeneration[lightSlot] == _streamGeneration) {
      const double now = CACurrentMediaTime();
      if (_tonePeakSpanStart == 0) {
        _tonePeakSpanStart = now;
      } else if (now - _tonePeakSpanStart >= 0.5) {
        _recentTonePeaks[_recentTonePeakCount % _recentTonePeaks.size()] = _tonePeakSpanTop;
        _recentTonePeakCount++;
        _tonePeakSpanStart = now;
        _tonePeakSpanTop = 0;
        if (_recentTonePeakCount >= _recentTonePeaks.size()) {
          _measuredPeakNits =
              std::max(_measuredPeakNits,
                       *std::min_element(_recentTonePeaks.begin(), _recentTonePeaks.end()));
        }
      }
      _tonePeakSpanTop =
          std::max(_tonePeakSpanTop, static_cast<double>(std::bit_cast<float>(sample.tonePeak)));
    }
  }
}

- (NSArray<NSString *> *)windowsAbove {
  NSMutableArray<NSString *> *names = [NSMutableArray array];
#if TARGET_OS_OSX
  NSWindow *window = self.window;
  if (!window || !window.visible) {
    return names;
  }
  // Window bounds come with the origin at the top left of the main screen
  const CGFloat top = NSScreen.screens.firstObject.frame.size.height;
  const NSRect frame = window.frame;
  const CGRect stream =
      CGRectMake(frame.origin.x, top - NSMaxY(frame), frame.size.width, frame.size.height);
  CFArrayRef list = CGWindowListCopyWindowInfo(
      kCGWindowListOptionOnScreenAboveWindow | kCGWindowListExcludeDesktopElements,
      (CGWindowID)window.windowNumber);
  for (NSDictionary *info in (__bridge NSArray *)list) {
    CGRect bounds = CGRectZero;
    NSDictionary *described = info[(__bridge NSString *)kCGWindowBounds];
    if (!described ||
        !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)described, &bounds)) {
      continue;
    }
    const double alpha = [info[(__bridge NSString *)kCGWindowAlpha] doubleValue];
    if (alpha <= 0 || !CGRectIntersectsRect(bounds, stream)) {
      continue;
    }
    NSString *owner = info[(__bridge NSString *)kCGWindowOwnerName] ?: @"an unnamed app";
    const long layer = [info[(__bridge NSString *)kCGWindowLayer] longValue];
    [names addObject:[NSString stringWithFormat:@"%@ (level %ld)", owner, layer]];
  }
  if (list) {
    CFRelease(list);
  }
#else
  UIWindow *window = self.window;
  if (!window) {
    return names;
  }
  // The scene's windows run from back to front within a level
  BOOL passed = NO;
  for (UIWindow *other in window.windowScene.windows) {
    if (other == window) {
      passed = YES;
      continue;
    }
    const BOOL above = other.windowLevel > window.windowLevel ||
                       (other.windowLevel == window.windowLevel && passed);
    if (!above || other.hidden || other.alpha <= 0 ||
        !CGRectIntersectsRect(other.frame, window.frame)) {
      continue;
    }
    NSString *kind = NSStringFromClass(other.rootViewController.class ?: other.class);
    [names addObject:[NSString stringWithFormat:@"%@ (level %.0f)", kind, other.windowLevel]];
  }
#endif
  return names;
}

- (NSArray<NSString *> *)appsAboveFullScreen {
  NSMutableOrderedSet<NSString *> *apps = [NSMutableOrderedSet orderedSet];
#if TARGET_OS_OSX
  NSWindow *window = self.window;
  // Windows on another Space list above a full-screen window out of sight, so it must be in sight
  if (!window || !window.visible || (window.styleMask & NSWindowStyleMaskFullScreen) == 0 ||
      !window.onActiveSpace || (window.occlusionState & NSWindowOcclusionStateVisible) == 0) {
    return @[];
  }
  // Window bounds come with the origin at the top left of the main screen
  const CGFloat top = NSScreen.screens.firstObject.frame.size.height;
  const NSRect frame = window.frame;
  const CGRect stream =
      CGRectMake(frame.origin.x, top - NSMaxY(frame), frame.size.width, frame.size.height);
  const pid_t own = NSProcessInfo.processInfo.processIdentifier;
  CFArrayRef list = CGWindowListCopyWindowInfo(
      kCGWindowListOptionOnScreenAboveWindow | kCGWindowListExcludeDesktopElements,
      (CGWindowID)window.windowNumber);
  for (NSDictionary *info in (__bridge NSArray *)list) {
    CGRect bounds = CGRectZero;
    NSDictionary *described = info[(__bridge NSString *)kCGWindowBounds];
    if ([info[(__bridge NSString *)kCGWindowOwnerPID] intValue] == own || !described ||
        !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)described, &bounds) ||
        [info[(__bridge NSString *)kCGWindowAlpha] doubleValue] <= 0 ||
        !CGRectIntersectsRect(bounds, stream)) {
      continue;
    }
    // Only an app someone can quit is named; the menu bar, Control Center, the Dock and other parts
    // of macOS come and go with what is done in them
    NSRunningApplication *app = [NSRunningApplication
        runningApplicationWithProcessIdentifier:[info[(__bridge NSString *)kCGWindowOwnerPID]
                                                    intValue]];
    if (!app || [app.bundleURL.path hasPrefix:@"/System/"] || app.localizedName.length == 0) {
      continue;
    }
    [apps addObject:app.localizedName];
  }
  if (list) {
    CFRelease(list);
  }
#endif
  return apps.array;
}

- (NSUInteger)generatedDrops {
  return _generatedDrops.load(std::memory_order_relaxed);
}

- (CNSurfaceStatistics)statistics {
  CNSurfaceStatistics result{};
  result.submitted = _submitted.load(std::memory_order_relaxed);
  result.completed = _completed.load(std::memory_order_relaxed);
  result.rejected = _rejected.load(std::memory_order_relaxed);
  result.noDrawable = _noDrawable.load(std::memory_order_relaxed);
  result.generatedDrops = _generatedDrops.load(std::memory_order_relaxed);
  result.replacedFrames = _replacedFrames.load(std::memory_order_relaxed);
  result.idleTicks = _idleTicks.load(std::memory_order_relaxed);
  result.refreshTicks = _refreshTicks.load(std::memory_order_relaxed);
  result.refreshTickMicroseconds = _refreshTickMicroseconds.load(std::memory_order_relaxed);
  result.requestedTickRates = _requestedTickRates.load(std::memory_order_relaxed);
  result.deadlineMisses = _deadlineMisses.load(std::memory_order_relaxed);
  {
    const std::lock_guard lock(_lock);
    result.gpuError = _gpuError;
    result.spatialUpscaling = _spatialInput != nil;
    result.advancedSpatial = _usedFSRCNN;
    result.advancedBudgetFallback = _fsrcnnBudgetFallback;
    result.sourceWidth = _sourceWidth;
    result.sourceHeight = _sourceHeight;
    result.outputWidth = _outputWidth;
    result.outputHeight = _outputHeight;
    result.tenBit = _inputTenBit;
    result.pq = _inputPQ;
    result.bt2020 = _inputBT2020;
    result.layerHDR = _layerHDR;
    result.toneMapSource = _toneMapSource;
    result.contentPeakNits = _contentPeakNits;
    result.referenceWhiteNits = _pictureAdjustment.hdrReferenceWhite;
    result.gpuMilliseconds = _gpuMilliseconds;
    result.diagnosticMode = _videoDiagnosticMode;
    result.lightMeasurements = _light.measurements();
    result.lightSeconds = _light.seconds(CFAbsoluteTimeGetCurrent());
    result.lightPeakNits = _light.peak();
    result.lightAverageNits = _light.average();
    result.lightAbovePercent = _light.above();
    result.maxCLL = _light.maxCLL();
    result.maxFALL = _light.maxFALL();
    result.sessionAbovePercent = _light.sessionAbove();
    result.sessionNearWhitePercent = _light.sessionNearWhite();
    result.markerNits = _light.marker();
    result.outputPeak = _light.outputPeak();
    result.maxOutput = _light.maxOutput();
    result.outputShare = _light.outputShare();
    result.maxOutputShare = _light.maxOutputShare();
    result.toneMapHeadroom = _screenHeadroom;
    result.markerOutput = _light.outputMarker();
    result.markerFollowsPointer = _markerFollowsPointer;
    result.markerVisible = _markerShown || _markerFollowsPointer;
    const video::PresentTimingSummary timing = _presentTiming.summary();
    result.presentTimingSequence = timing.sequence;
    result.presentMeanMilliseconds = timing.mean_ms;
    result.presentP95Milliseconds = timing.p95_ms;
    result.presentBestMilliseconds = timing.best_ms;
    result.presentIntervals8 = timing.intervals[0];
    result.presentIntervals17 = timing.intervals[1];
    result.presentIntervals25 = timing.intervals[2];
    result.presentIntervals33 = timing.intervals[3];
    result.presentRepeats = timing.repeats;
    // Without V-Sync frames reach the screen whenever they are ready, so the step says nothing of
    // its refreshes
    result.presentShortestStepMilliseconds =
        _presentationMode.load(std::memory_order_relaxed) == CNPresentationModeImmediate
            ? 0
            : timing.shortest_step_ms;
    result.presentQueuedMilliseconds = timing.stages_ms[0];
    result.presentDispatchMilliseconds = timing.stages_ms[1];
    result.presentGPUWaitMilliseconds = timing.stages_ms[2];
    result.presentGPUMilliseconds = timing.stages_ms[3];
    result.presentToScreenMilliseconds = timing.stages_ms[4];
    result.presentTargetMilliseconds = timing.stages_ms[5];
    result.presentMotionMeanMilliseconds = timing.motion_mean_ms;
    result.presentMotionP95Milliseconds = timing.motion_p95_ms;
  }
  result.statisticsOverPicture = _statisticsOverPicture.load(std::memory_order_relaxed);
  result.windowed = _windowed.load(std::memory_order_relaxed);
  result.presentationFrameRate = self.presentationFrameRate;
  result.presentationMode = self.presentationMode;
  result.width = self.bounds.size.width;
  result.height = self.bounds.size.height;
  result.attached = self.window != nil;
#if TARGET_OS_OSX
  NSScreen *screen = self.window.screen ?: NSScreen.mainScreen;
  if (screen) {
    result.displayMaximumFPS = screen.maximumFramesPerSecond;
    result.displayMaximumEDR = screen.maximumExtendedDynamicRangeColorComponentValue;
    result.displayPotentialEDR = screen.maximumPotentialExtendedDynamicRangeColorComponentValue;
  }
#else
  UIScreen *screen = self.window.screen;
  if (screen) {
    result.displayMaximumFPS = screen.maximumFramesPerSecond;
    result.displayMaximumEDR = screen.currentEDRHeadroom;
    result.displayPotentialEDR = screen.potentialEDRHeadroom;
  }
#endif
  return result;
}

- (void)noteStages:(const video::FrameStages &)stages {
  const std::lock_guard lock(_lock);
  _presentTiming.note(stages);
}

#if !TARGET_OS_OSX
/// Asks again for the refresh rate once the surface is on a screen, which says how fast it goes.
- (void)didMoveToWindow {
  [super didMoveToWindow];
  if (!_powerStateChanged) {
    __weak CNVideoSurface *weakSelf = self;
    _powerStateChanged = [NSNotificationCenter.defaultCenter
        addObserverForName:NSProcessInfoPowerStateDidChangeNotification
                    object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) {
                  [weakSelf updateRefreshRateHint];
                  // The screen can still report its slower rate just after Low Power Mode turns
                  // off, so it is read again each second for up to half a minute
                  for (int64_t second = 1; second <= 30; second++) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, second * (int64_t)NSEC_PER_SEC),
                                   dispatch_get_main_queue(), ^{
                                     [weakSelf updateRefreshRateHint];
                                   });
                  }
                }];
  }
  [self updateRefreshRateHint];
}
#endif

- (void)close {
  CNDisplayLinkThread *displayLink = nil;
  {
    const std::lock_guard lock(_lock);
    _closed = YES;
    _pending.clear();
    displayLink = _displayLink;
    _displayLink = nil;
  }
  [displayLink close];
  [self updateRefreshRateHint];
}

- (void)dealloc {
  [_displayLink close];
#if !TARGET_OS_OSX
  if (_powerStateChanged) {
    [NSNotificationCenter.defaultCenter removeObserver:_powerStateChanged];
  }
  CADisplayLink *hint = _refreshRateHint;
  dispatch_async(dispatch_get_main_queue(), ^{
    [hint invalidate];
  });
#endif
}

@end
