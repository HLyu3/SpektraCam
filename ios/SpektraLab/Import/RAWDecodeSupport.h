//  RAWDecodeSupport.h — Core Image's RAW filter set up for a scene-linear decode.

#import <Foundation/Foundation.h>
#import <CoreImage/CoreImage.h>

NS_ASSUME_NONNULL_BEGIN

/// The sensor's picture, without Apple's look: nil when Core Image cannot develop the file or hands back only its
/// embedded preview. In Objective-C because a CIRAWFilter subclass may lack a setter Swift believes it has, and the
/// exception that raises can only be caught here.
CIImage * _Nullable SPKDecodeRAWImage(NSData *data, NSString * _Nullable identifierHint);

NS_ASSUME_NONNULL_END
