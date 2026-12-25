#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, CNVideoUpscaler) {
  CNVideoUpscalerDisabled = 0,
  CNVideoUpscalerMetalFX = 1,
  CNVideoUpscalerAdvancedSpatial = 2
};

/// When decoded frames reach the screen.
typedef NS_ENUM(NSInteger, CNPresentationMode) {
  /// Each frame is drawn as it arrives and shown without waiting for a refresh, which can tear. Mac
  /// only; elsewhere it behaves as CNPresentationModeSynced.
  CNPresentationModeImmediate = 0,
  /// Each frame is drawn as it arrives and shown at the next refresh.
  CNPresentationModeSynced = 1,
  /// Frames are shown in order on display refresh ticks, a frame that arrives early waiting for the
  /// next one.
  CNPresentationModePaced = 2
};

typedef NS_ENUM(NSInteger, CNVideoDiagnosticMode) {
  CNVideoDiagnosticModeOff = 0,
  CNVideoDiagnosticModeHDRHeatmap = 1,
  CNVideoDiagnosticModeHighlightClipping = 2
};
