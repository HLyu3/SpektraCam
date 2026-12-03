#import "LibRawDecodeSupport.h"

#include "LibRaw/raw_decoder.hpp"
#include "LibRaw/raw_camera.hpp"
#include <libraw/libraw.h>

#include <array>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <memory>
#include <string>
#include <utility>
#include <vector>

static thread_local std::string gLastError;

struct SPKLibRawFrame {
    std::vector<float> pixels;
};

const char *SPKLibRawLastError(void) {
    return gLastError.c_str();
}

namespace {

void center_crop(std::vector<float> &pixels, uint32_t &width, uint32_t &height,
                 double aspect, double targetAspect) {
    if (width <= 0 || height <= 0) return;
    if (targetAspect <= 0) {
        if (aspect <= 0) return;
        const double sourceAspect = double(width) / double(height);
        targetAspect = sourceAspect >= 1.0 ? aspect : 1.0 / aspect;
    }
    const double sourceAspect = double(width) / double(height);
    uint32_t cropWidth = width, cropHeight = height;
    if (sourceAspect > targetAspect) {
        cropWidth = std::max<uint32_t>(1, uint32_t(std::llround(height * targetAspect)));
    } else if (sourceAspect < targetAspect) {
        cropHeight = std::max<uint32_t>(1, uint32_t(std::llround(width / targetAspect)));
    }
    cropWidth = std::min(cropWidth, width);
    cropHeight = std::min(cropHeight, height);
    if (cropWidth == width && cropHeight == height) return;
    const uint32_t x = (width - cropWidth) / 2;
    const uint32_t y = (height - cropHeight) / 2;
    // Work in place so a full-resolution export does not hold the complete
    // source and a second cropped frame at the same time.
    for (uint32_t row = 0; row < cropHeight; ++row) {
        const std::size_t from = (std::size_t(y + row) * width + x) * 3;
        const std::size_t to = std::size_t(row) * cropWidth * 3;
        std::memmove(pixels.data() + to, pixels.data() + from,
                     std::size_t(cropWidth) * 3 * sizeof(float));
    }
    pixels.resize(std::size_t(cropWidth) * cropHeight * 3);
    pixels.shrink_to_fit();
    width = cropWidth;
    height = cropHeight;
}

// The camera's own crop (upstream 2.4.2's helper, `--crop camera`): LibRaw's first inset crop (a DNG's DefaultCrop,
// the maker's recommended area) -- Core Image's frame to a pixel or two. Its rectangle is in the unturned sensor's
// coordinates, margins included; the output is turned by `flip` as dcraw turns it (bit 4 swaps rows and columns, bit 2
// reverses rows, bit 1 columns). A frame that is not the visible area turned, or a crop not inside it, is left whole.
void camera_crop(spk::io::DecodedRaw &decoded, const libraw_image_sizes_t &sizes) {
    const auto &c = sizes.raw_inset_crops[0];
    const long W = sizes.width, H = sizes.height;
    const long x0 = long(c.cleft) - sizes.left_margin, y0 = long(c.ctop) - sizes.top_margin;
    const long cw = c.cwidth, ch = c.cheight;
    const int flip = sizes.flip;
    const bool turned = flip & 4;
    const long ow = turned ? H : W, oh = turned ? W : H;
    const bool fits = c.cleft != 0xFFFF && cw > 0 && ch > 0 && x0 >= 0 && y0 >= 0 && x0 + cw <= W && y0 + ch <= H;
    if (!fits || long(decoded.width) != ow || long(decoded.height) != oh) return;
    if (cw == W && ch == H) return;
    const long sy = (flip & 2) ? H - y0 - ch : y0, sx = (flip & 1) ? W - x0 - cw : x0;
    const long left = turned ? sy : sx, top = turned ? sx : sy;
    const long nw = turned ? ch : cw, nh = turned ? cw : ch;
    std::vector<float> cropped(size_t(nw) * size_t(nh) * 3);
    for (long r = 0; r < nh; ++r)
        std::memcpy(&cropped[size_t(r) * nw * 3], &decoded.rgb[(size_t(top + r) * ow + left) * 3], size_t(nw) * 3 * sizeof(float));
    decoded.rgb.swap(cropped);
    decoded.width = std::uint32_t(nw);
    decoded.height = std::uint32_t(nh);
}

std::vector<float> resample(const std::vector<float> &source,
                            NSInteger width, NSInteger height,
                            NSInteger maxLongEdge) {
    const NSInteger longEdge = std::max(width, height);
    if (maxLongEdge <= 0 || longEdge <= maxLongEdge) return {};

    const double scale = double(maxLongEdge) / double(longEdge);
    const NSInteger targetWidth = std::max<NSInteger>(1, std::llround(width * scale));
    const NSInteger targetHeight = std::max<NSInteger>(1, std::llround(height * scale));
    std::vector<float> output(std::size_t(targetWidth) * targetHeight * 3);

    const double xStep = double(width) / double(targetWidth);
    const double yStep = double(height) / double(targetHeight);
    for (NSInteger y = 0; y < targetHeight; ++y) {
        const double sourceY = (y + 0.5) * yStep - 0.5;
        const NSInteger y0 = std::clamp<NSInteger>(NSInteger(std::floor(sourceY)), 0, height - 1);
        const NSInteger y1 = std::min<NSInteger>(y0 + 1, height - 1);
        const float fy = float(std::clamp(sourceY - y0, 0.0, 1.0));
        for (NSInteger x = 0; x < targetWidth; ++x) {
            const double sourceX = (x + 0.5) * xStep - 0.5;
            const NSInteger x0 = std::clamp<NSInteger>(NSInteger(std::floor(sourceX)), 0, width - 1);
            const NSInteger x1 = std::min<NSInteger>(x0 + 1, width - 1);
            const float fx = float(std::clamp(sourceX - x0, 0.0, 1.0));

            const std::size_t i00 = (std::size_t(y0) * width + x0) * 3;
            const std::size_t i10 = (std::size_t(y0) * width + x1) * 3;
            const std::size_t i01 = (std::size_t(y1) * width + x0) * 3;
            const std::size_t i11 = (std::size_t(y1) * width + x1) * 3;
            const std::size_t out = (std::size_t(y) * targetWidth + x) * 3;
            for (int channel = 0; channel < 3; ++channel) {
                const float top = source[i00 + channel] * (1 - fx) + source[i10 + channel] * fx;
                const float bottom = source[i01 + channel] * (1 - fx) + source[i11 + channel] * fx;
                output[out + channel] = top * (1 - fy) + bottom * fy;
            }
        }
    }
    return output;
}

}  // namespace

SPKLibRawFrameRef SPKLibRawDecode(NSData *data,
                                  NSString *filenameExtension,
                                  NSInteger maxLongEdge,
                                  double aspect,
                                  double targetAspect,
                                  double scale,
                                  NSInteger *width,
                                  NSInteger *height) {
    gLastError.clear();
    if (data.length == 0) {
        gLastError = "RAW file is empty";
        return nil;
    }

    NSString *extension = filenameExtension.length > 0 ? filenameExtension : @"raw";
    NSString *temporary = [NSTemporaryDirectory()
        stringByAppendingPathComponent:[NSString stringWithFormat:@"spektralab-%@.%@",
                                                                  NSUUID.UUID.UUIDString,
                                                                  extension]];
    NSURL *url = [NSURL fileURLWithPath:temporary];
    if (![data writeToURL:url options:NSDataWritingAtomic error:nil]) {
        gLastError = "could not stage the RAW file for decoding";
        return nil;
    }

    // The camera's facts from an open without an unpack (cheap): its sizes for the camera crop, and its daylight
    // multipliers for a file with no as-shot white balance.
    libraw_image_sizes_t sizes{};
    std::array<float, 4> daylight{};
    bool opened = false, facts = false;
    {
        auto meta = std::make_unique<spk::io::detail::CameraLibRaw>();
        if (meta->open_file(url.fileSystemRepresentation) == LIBRAW_SUCCESS) {
            opened = true;
            sizes = meta->imgdata.sizes;
            const float *pre = meta->imgdata.color.pre_mul;
            for (int c = 0; c < 4; ++c) daylight[c] = pre[c] > 0 ? pre[c] : pre[1];
            facts = daylight[0] > 0 && daylight[1] > 0 && daylight[2] > 0;
        }
    }

    spk::io::DecodedRaw decoded;
    std::string error;
    bool ok = spk::io::decode_raw_compatible(url.fileSystemRepresentation, decoded, error);
    // A file with no as-shot white balance (Mamiya ZD, some old backs): the same policy at the camera's daylight
    // balance (upstream 2.4.2's user white balance; until 2026-12-03 a LibRaw decode of our own, without the policy).
    if (!ok && facts && error.find("white balance") != std::string::npos) {
        error.clear();
        ok = spk::io::decode_raw_compatible(url.fileSystemRepresentation, &daylight, decoded, error);
    }
    if (ok && opened) camera_crop(decoded, sizes);
    [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
    if (!ok) {
        gLastError = error.empty() ? "LibRaw could not decode this file" : error;
        return nil;
    }
    if (decoded.rgb.empty() || decoded.width == 0 || decoded.height == 0) {
        gLastError = "LibRaw returned an empty frame";
        return nil;
    }

    center_crop(decoded.rgb, decoded.width, decoded.height, aspect, targetAspect);

    std::vector<float> reduced = resample(decoded.rgb, decoded.width, decoded.height, maxLongEdge);
    const bool didResample = !reduced.empty();
    const NSInteger resolvedWidth = didResample
        ? std::max<NSInteger>(1, std::llround(decoded.width
            * (double(maxLongEdge) / double(std::max(decoded.width, decoded.height)))))
        : decoded.width;
    const NSInteger resolvedHeight = didResample
        ? std::max<NSInteger>(1, std::llround(decoded.height
            * (double(maxLongEdge) / double(std::max(decoded.width, decoded.height)))))
        : decoded.height;

    auto *result = new SPKLibRawFrame{
        didResample ? std::move(reduced) : std::move(decoded.rgb)
    };
    // Core Image's exposure (upstream's `--scale`): LibRaw applies no baseline exposure of its own.
    if (scale > 0 && scale != 1) for (float &v : result->pixels) v *= float(scale);

    if (width) *width = resolvedWidth;
    if (height) *height = resolvedHeight;
    return result;
}

const float *SPKLibRawFramePixels(SPKLibRawFrameRef frame) {
    if (!frame) return nullptr;
    auto *decoded = static_cast<SPKLibRawFrame *>(frame);
    return decoded->pixels.empty() ? nullptr : decoded->pixels.data();
}

void SPKLibRawFrameFree(SPKLibRawFrameRef frame) {
    delete static_cast<SPKLibRawFrame *>(frame);
}
