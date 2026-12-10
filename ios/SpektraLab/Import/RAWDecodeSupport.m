//  RAWDecodeSupport.m — see the header.

#import "RAWDecodeSupport.h"
#import <CoreImage/CIRAWFilter.h>

/// Runs one setting; a filter that does not have it is logged and left as it is.
static void SPKSet(CIRAWFilter *raw, NSString *what, void (^set)(CIRAWFilter *)) {
    @try { set(raw); } @catch (NSException *e) { NSLog(@"SpektraLab RAW option %@ unavailable: %@", what, e.reason); }
}

CIImage *SPKDecodeRAWImage(NSData *data, NSString *identifierHint) {
    @try {
        CIRAWFilter *raw = [CIRAWFilter filterWithImageData:data identifierHint:identifierHint];
        if (raw == nil) return nil;

        // Settings › 镜头校正 (default on): the distortion and vignetting correction the file describes.
        NSNumber *lens = [NSUserDefaults.standardUserDefaults objectForKey:@"SpektraLab.lensCorrection"];
        const BOOL correctLens = lens == nil || lens.boolValue;
        SPKSet(raw, @"lens correction", ^(CIRAWFilter *r) { if (r.isLensCorrectionSupported) r.lensCorrectionEnabled = correctLens; });
        SPKSet(raw, @"draft mode", ^(CIRAWFilter *r) { r.draftModeEnabled = NO; });
        // Upstream's decode (`RawExposure.recipe`, source-reference.2): the file's exposure reference kept, one stop
        // added, no shadow bias. Core Image's default bias (3, 5 on an iPhone DNG) crushed an iPhone RAW's shadows.
        SPKSet(raw, @"exposure reference", ^(CIRAWFilter *r) {
            r.baselineExposure = r.baselineExposure;
            r.exposure = 1;
            r.shadowBias = 0;
        });
        // None of Apple's look: no boost, no gamut mapping, no local tone mapping, no EDR.
        SPKSet(raw, @"boost", ^(CIRAWFilter *r) { r.boostAmount = 0; });
        SPKSet(raw, @"shadow boost", ^(CIRAWFilter *r) { r.boostShadowAmount = 0; });
        SPKSet(raw, @"gamut mapping", ^(CIRAWFilter *r) { r.gamutMappingEnabled = NO; });
        SPKSet(raw, @"local tone map", ^(CIRAWFilter *r) { r.localToneMapAmount = 0; });
        SPKSet(raw, @"extended dynamic range", ^(CIRAWFilter *r) { r.extendedDynamicRangeAmount = 0; });

        CIImage *output = raw.outputImage;
        if (output == nil) return nil;
        // An output under half the filter's own native size is the embedded preview, not the sensor frame.
        const CGSize native = raw.nativeSize, got = output.extent.size;
        const CGFloat nativeLong = MAX(native.width, native.height), gotLong = MAX(got.width, got.height);
        if (nativeLong > 0 && gotLong > 0 && gotLong < nativeLong / 2) {
            NSLog(@"SpektraLab Core Image RAW returned %.0fx%.0f for a %.0fx%.0f frame",
                  got.width, got.height, native.width, native.height);
            return nil;
        }
        return output;
    } @catch (NSException *e) {
        NSLog(@"SpektraLab could not decode RAW: %@", e.reason);
        return nil;
    }
}
