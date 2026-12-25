#import "VideoDecoderClient.h"

typedef struct {
  CNVideoSubmitResult result;
  OSStatus status;
  BOOL configuring;
} CNEncodedVideoSubmission;

@interface CNLiveEncodedVideo : NSObject
/// Creates a decoder for H.264 or HEVC, decoding to 10-bit frames only when `tenBit` is set, for
/// HDR; an SDR stream is 8-bit, so 8-bit frames lose nothing and are what frame generation takes.
- (instancetype)initWithHEVC:(BOOL)hevc tenBit:(BOOL)tenBit;
@property(nonatomic) BOOL hevc;
@property(nonatomic, readonly) NSUInteger rebuilds;
- (CNEncodedVideoSubmission)submit:(const uint8_t *)bytes
                            length:(size_t)length
                            header:(const uint8_t *)header
                      headerLength:(size_t)headerLength
                            output:(CNVideoOutput)output;
- (void)stop;
@end
