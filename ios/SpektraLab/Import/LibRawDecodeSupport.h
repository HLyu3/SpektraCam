//  LibRawDecodeSupport.h — upstream's LibRaw decoder (`Import/LibRaw/`), for the RAWs Core Image cannot develop.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

/// A decoded frame: float RGB, three channels, top row first, linear ProPhoto RGB. Free with `SPKLibRawFrameFree`.
typedef void *SPKLibRawFrameRef;

/// Decodes a RAW file's bytes. `filenameExtension` tells LibRaw the container; `maxLongEdge` 0 = full size;
/// `targetAspect` (width / height) 0 = uncut; every value is multiplied by `scale`. NULL on failure, with the reason
/// in `SPKLibRawLastError`.
SPKLibRawFrameRef _Nullable SPKLibRawDecode(NSData *data, NSString * _Nullable filenameExtension,
                                            NSInteger maxLongEdge, double targetAspect, double scale,
                                            NSInteger *width, NSInteger *height);

const float * _Nullable SPKLibRawFramePixels(SPKLibRawFrameRef frame);
void SPKLibRawFrameFree(SPKLibRawFrameRef _Nullable frame);

/// Why this thread's last `SPKLibRawDecode` failed; "" after a success.
const char *SPKLibRawLastError(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
