//  LibRawDecodeSupport.mm — see the header. The decode itself is upstream's (`LibRaw/raw_decoder.cpp`, the Mac's
//  raw-helper); this file stages the bytes, takes the camera's crop, cuts the aspect, scales and hands the frame over.

#import "LibRawDecodeSupport.h"

#include "LibRaw/raw_decoder.hpp"
#include "LibRaw/raw_camera.hpp"
#include <libraw/libraw.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

namespace {

thread_local std::string lastError;

struct Frame {
    std::vector<float> rgb;
    long width = 0, height = 0;
};

// The camera's own crop (upstream 2.4.2's helper, `--crop camera`): LibRaw's first inset crop (a DNG's DefaultCrop,
// the maker's recommended area) -- Core Image's frame to a pixel or two. Its rectangle is in the unturned sensor's
// coordinates, margins included; the output is turned by `flip` as dcraw turns it (bit 4 swaps rows and columns, bit 2
// reverses rows, bit 1 columns). A frame that is not the visible area turned, or a crop not inside it, is left whole.
void crop_turned(spk::io::DecodedRaw &decoded, long W, long H, long x0, long y0, long cw, long ch, int flip);

void camera_crop(spk::io::DecodedRaw &decoded, const libraw_image_sizes_t &sizes) {
    const auto &c = sizes.raw_inset_crops[0];
    const long W = sizes.width, H = sizes.height;
    const long x0 = long(c.cleft) - sizes.left_margin, y0 = long(c.ctop) - sizes.top_margin;
    const long cw = c.cwidth, ch = c.cheight;
    const int flip = sizes.flip;
    const bool turned = flip & 4;
    const long ow = turned ? H : W, oh = turned ? W : H;
    const bool fits = c.cleft != 0xFFFF && cw > 0 && ch > 0 && x0 >= 0 && y0 >= 0 && x0 + cw <= W && y0 + ch <= H;
    if (!fits || (cw == W && ch == H)) return;
    // A half-size decode (`half_size`) is the frame at (n + 1) / 2 a side: the crop is halved with it.
    long s = 0;
    if (long(decoded.width) == ow && long(decoded.height) == oh) s = 1;
    else if (long(decoded.width) == (ow + 1) / 2 && long(decoded.height) == (oh + 1) / 2) s = 2;
    if (s == 0) return;
    if (s == 2) {
        const long Ws = (W + 1) / 2, Hs = (H + 1) / 2, xs = x0 / 2, ys = y0 / 2;
        return crop_turned(decoded, Ws, Hs, xs, ys, std::min(cw / 2, Ws - xs), std::min(ch / 2, Hs - ys), flip);
    }
    crop_turned(decoded, W, H, x0, y0, cw, ch, flip);
}

/// `camera_crop`'s rectangle (x0, y0, cw, ch in the unturned W × H frame) cut out of the turned output.
void crop_turned(spk::io::DecodedRaw &decoded, long W, long H, long x0, long y0, long cw, long ch, int flip) {
    const bool turned = flip & 4;
    const long ow = turned ? H : W;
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


/// The centred `targetAspect` (width / height) part of the frame, moved down in place: a full-size export never holds
/// the whole frame and the cut one together.
void cutAspect(Frame &f, double targetAspect) {
    if (targetAspect <= 0 || f.width <= 0 || f.height <= 0) return;
    const bool wide = double(f.width) / double(f.height) > targetAspect;
    const long w = wide ? std::clamp(long(std::llround(f.height * targetAspect)), 1L, f.width) : f.width;
    const long h = wide ? f.height : std::clamp(long(std::llround(f.width / targetAspect)), 1L, f.height);
    if (w == f.width && h == f.height) return;
    const long x = (f.width - w) / 2, y = (f.height - h) / 2;
    for (long row = 0; row < h; ++row)
        std::memmove(&f.rgb[size_t(row) * w * 3], &f.rgb[(size_t(y + row) * f.width + x) * 3], size_t(w) * 3 * sizeof(float));
    f.rgb.resize(size_t(w) * h * 3);
    f.rgb.shrink_to_fit();
    f.width = w;
    f.height = h;
}

/// Scales the frame down to `longEdge` by averaging each output pixel's whole area (no aliasing at large reductions,
/// where a two-tap bilinear skipped most pixels), multiplying by `gain` on the way; only the gain when no smaller.
void shrink(Frame &f, long longEdge, float gain) {
    const long longest = std::max(f.width, f.height);
    if (longEdge <= 0 || longest <= longEdge) {
        if (gain != 1) for (float &v : f.rgb) v *= gain;
        return;
    }
    const double k = double(longEdge) / double(longest);
    const long w = std::max(1L, long(std::llround(f.width * k))), h = std::max(1L, long(std::llround(f.height * k)));
    // Each output column / row covers [a, b) of the source, as fractions at its ends.
    struct Span { long first, last; float headWeight, tailWeight, total; };
    auto spans = [](long from, long to) {
        std::vector<Span> out(static_cast<size_t>(to));
        const double step = double(from) / double(to);
        for (long i = 0; i < to; ++i) {
            const double a = i * step, b = std::min(double(from), (i + 1) * step);
            const long first = long(a), last = std::min(from - 1, long(std::ceil(b)) - 1);
            const float head = float(first + 1 - a), tail = float(b - last);
            out[size_t(i)] = {first, last, first == last ? float(b - a) : head, first == last ? 0 : tail, float(b - a)};
        }
        return out;
    };
    const auto cols = spans(f.width, w), rows = spans(f.height, h);
    // Columns first, into a w-wide frame of the source's height; then rows.
    std::vector<float> narrow(size_t(w) * f.height * 3);
    for (long y = 0; y < f.height; ++y) {
        const float *src = &f.rgb[size_t(y) * f.width * 3];
        float *dst = &narrow[size_t(y) * w * 3];
        for (long x = 0; x < w; ++x) {
            const Span &s = cols[size_t(x)];
            for (int c = 0; c < 3; ++c) {
                float sum = src[s.first * 3 + c] * s.headWeight;
                for (long i = s.first + 1; i < s.last; ++i) sum += src[i * 3 + c];
                if (s.last > s.first) sum += src[s.last * 3 + c] * s.tailWeight;
                dst[x * 3 + c] = sum / s.total;
            }
        }
    }
    std::vector<float>().swap(f.rgb);
    std::vector<float> out(size_t(w) * h * 3);
    for (long y = 0; y < h; ++y) {
        const Span &s = rows[size_t(y)];
        float *dst = &out[size_t(y) * w * 3];
        auto add = [&](long row, float weight) {
            const float *src = &narrow[size_t(row) * w * 3];
            for (long i = 0; i < w * 3; ++i) dst[i] += src[i] * weight;
        };
        add(s.first, s.headWeight);
        for (long r = s.first + 1; r < s.last; ++r) add(r, 1);
        if (s.last > s.first) add(s.last, s.tailWeight);
        const float scale = gain / s.total;
        for (long i = 0; i < w * 3; ++i) dst[i] *= scale;
    }
    f.rgb.swap(out);
    f.width = w;
    f.height = h;
}

/// The file's camera facts from an open without an unpack (cheap): sizes, and daylight multipliers when it has them.
struct Facts {
    bool opened = false;
    libraw_image_sizes_t sizes{};
    std::array<float, 4> daylight{};
    bool hasDaylight = false;
};

Facts readFacts(const char *path) {
    Facts facts;
    auto raw = std::make_unique<spk::io::detail::CameraLibRaw>();
    if (raw->open_file(path) != LIBRAW_SUCCESS) return facts;
    facts.opened = true;
    facts.sizes = raw->imgdata.sizes;
    const float *pre = raw->imgdata.color.pre_mul;
    for (int c = 0; c < 4; ++c) facts.daylight[size_t(c)] = pre[c] > 0 ? pre[c] : pre[1];
    facts.hasDaylight = facts.daylight[0] > 0 && facts.daylight[1] > 0 && facts.daylight[2] > 0;
    return facts;
}

}  // namespace

SPKLibRawFrameRef SPKLibRawDecode(NSData *data, NSString *filenameExtension, NSInteger maxLongEdge,
                                  double targetAspect, double scale, NSInteger *width, NSInteger *height) {
    lastError.clear();
    if (data.length == 0) { lastError = "the RAW file is empty"; return nullptr; }

    // Upstream's decoder reads a path: the bytes go to a private temporary file, named with the container's
    // extension (LibRaw tells some formats apart by it), removed whatever happens.
    NSString *ext = filenameExtension.length > 0 ? filenameExtension : @"raw";
    NSURL *file = [NSFileManager.defaultManager.temporaryDirectory
        URLByAppendingPathComponent:[NSString stringWithFormat:@"spektralab-%@.%@", NSUUID.UUID.UUIDString, ext]];
    if (![data writeToURL:file atomically:NO]) { lastError = "could not stage the RAW file for decoding"; return nullptr; }
    struct Remove { NSURL *url; ~Remove() { [NSFileManager.defaultManager removeItemAtURL:url error:nil]; } } remove{file};
    const char *path = file.fileSystemRepresentation;

    const Facts facts = readFacts(path);
    // A frame at most half the sensor's size needs no full demosaic (`half_size`): a quarter of the memory and time.
    const long sensorLong = std::max<long>(facts.sizes.width, facts.sizes.height);
    const bool half = facts.opened && maxLongEdge > 0 && sensorLong > 0 && maxLongEdge * 2 <= sensorLong;
    spk::io::DecodedRaw decoded;
    std::string error;
    bool ok = spk::io::decode_raw_compatible(path, nullptr, decoded, error, half);
    // No as-shot white balance (Mamiya ZD, some old backs): the same decode at the camera's daylight balance.
    if (!ok && facts.hasDaylight && error.find("white balance") != std::string::npos) {
        error.clear();
        ok = spk::io::decode_raw_compatible(path, &facts.daylight, decoded, error, half);
    }
    if (!ok) { lastError = error.empty() ? "LibRaw could not decode this file" : error; return nullptr; }
    if (facts.opened) camera_crop(decoded, facts.sizes);
    if (decoded.rgb.empty() || decoded.width == 0 || decoded.height == 0) {
        lastError = "LibRaw returned an empty frame";
        return nullptr;
    }

    auto *frame = new Frame{std::move(decoded.rgb), long(decoded.width), long(decoded.height)};
    cutAspect(*frame, targetAspect);
    shrink(*frame, long(maxLongEdge), scale > 0 ? float(scale) : 1);
    if (width) *width = frame->width;
    if (height) *height = frame->height;
    return frame;
}

const float *SPKLibRawFramePixels(SPKLibRawFrameRef frame) {
    auto *f = static_cast<Frame *>(frame);
    return f && !f->rgb.empty() ? f->rgb.data() : nullptr;
}

void SPKLibRawFrameFree(SPKLibRawFrameRef frame) { delete static_cast<Frame *>(frame); }

const char *SPKLibRawLastError(void) { return lastError.c_str(); }
