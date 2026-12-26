#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^CNInterpolatedFrameHandler)(CVPixelBufferRef frame, BOOL generated);

@interface CNFrameInterpolationClient : NSObject
@property(nonatomic, readonly) BOOL supported;
@property(nonatomic, readonly) NSDictionary<NSString *, NSNumber *> *statistics;
/// The last reason frames were not generated, or `nil` while none came up.
@property(nonatomic, readonly, nullable) NSString *problem;
/// Whether the interpolator turned down the stream's frames, so none are generated until frame
/// generation is turned on again.
@property(nonatomic, readonly) BOOL declining;
/// Called, on the client's queue, when ``declining`` changes, so the player can show frames at the
/// stream's own rate rather than on doubled refresh ticks with nothing between them.
@property(atomic, copy, nullable) void (^decliningChanged)(void);
/// Whether three frames between decoded ones kept taking longer than a frame to generate, so the
/// player generates one instead. Reported through ``decliningChanged``; cleared by
/// ``clearTooSlowForThree``.
@property(nonatomic, readonly) BOOL tooSlowForThree;
/// Lets three frames between decoded ones be tried again, as for a new stream.
- (void)clearTooSlowForThree;
- (void)setSourceFrameRate:(NSInteger)frameRate;
- (void)setEnabled:(BOOL)enabled;
/// How many frames to generate between two decoded ones, from 1 to 3.
- (void)setFramesBetween:(NSInteger)count;
- (void)offer:(CVPixelBufferRef)frame handler:(CNInterpolatedFrameHandler)handler;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
