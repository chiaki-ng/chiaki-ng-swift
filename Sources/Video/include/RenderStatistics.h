#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, CNToneMapSource) {
  CNToneMapSourceNone,
  CNToneMapSourceStream,
  CNToneMapSourceDefault,
};

typedef struct {
  NSUInteger submitted;
  NSUInteger completed;
  NSUInteger rejected;
  NSUInteger noDrawable;
  NSUInteger generatedDrops;
  NSUInteger replacedFrames;
  NSUInteger idleTicks;
  NSUInteger deadlineMisses;
  NSInteger gpuError;
  BOOL spatialUpscaling;
  BOOL advancedSpatial;
  BOOL advancedBudgetFallback;
  NSUInteger sourceWidth;
  NSUInteger sourceHeight;
  NSUInteger outputWidth;
  NSUInteger outputHeight;
  BOOL tenBit;
  BOOL pq;
  BOOL bt2020;
  BOOL layerHDR;
  CNToneMapSource toneMapSource;
  double contentPeakNits;
  double referenceWhiteNits;
  double gpuMilliseconds;
  NSInteger presentationFrameRate;
  /// The CNPresentationMode frames are shown with.
  NSInteger presentationMode;
  NSInteger diagnosticMode;
  double width;
  double height;
  BOOL attached;
  NSInteger displayMaximumFPS;
  double displayMaximumEDR;
  double displayPotentialEDR;
  NSUInteger lightMeasurements;
  double lightSeconds;
  double lightPeakNits;
  double lightAverageNits;
  double lightAbovePercent;
  double maxCLL;
  double maxFALL;
  double sessionAbovePercent;
  double sessionNearWhitePercent;
  double markerNits;
  BOOL markerFollowsPointer;
  BOOL markerVisible;
  uint64_t presentTimingSequence;
  double presentMeanMilliseconds;
  double presentP95Milliseconds;
  double presentBestMilliseconds;
  NSUInteger presentIntervals8;
  NSUInteger presentIntervals17;
  NSUInteger presentIntervals25;
  NSUInteger presentIntervals33;
  double presentQueuedMilliseconds;
  double presentDispatchMilliseconds;
  double presentGPUWaitMilliseconds;
  double presentGPUMilliseconds;
  double presentToScreenMilliseconds;
  double presentTargetMilliseconds;
} CNSurfaceStatistics;
