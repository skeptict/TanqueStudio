//
//  DTTensorDecoder.mm
//  DrawThingsStudio
//
//  Decodes Draw Things NNC tensor blobs stored in the `tensors` SQLite table.
//
//  Storage format (from s4nnc / NNC / CCV):
//    CREATE TABLE tensors (name TEXT, type INTEGER, format INTEGER,
//                          datatype INTEGER, dim BLOB, data BLOB, PRIMARY KEY (name))
//
//  Codec IDs (upper 32 bits of the `type` column):
//    0x000f7217  fpzip   — floating-point lossy/lossless compression
//    0x00000217  zip     — zlib DEFLATE
//    0           none    — raw bytes
//
//  CCV datatype constants (lower 32 bits of `datatype`):
//    0x04000  CCV_32F   Float32
//    0x20000  CCV_16F   Float16
//
//  Only clip audio (Float32) is decoded here. Full-size images go through
//  DTFullSizeImageExport and the DT gRPC client's `ImageHelpers.dtTensorToImage`; the
//  image decoder that used to live here returned nil for every fpzip tensor
//  and mapped the wrong value range, and was removed.
//

#import "DTTensorDecoder.h"
#include "fpzip.h"        // LLNL fpzip (bundled in DrawThingsStudio/fpzip/)
#include <zlib.h>
#include <cstring>
#include <cmath>

// ── CCV constants ────────────────────────────────────────────────────────────

static const int32_t CCV_32F  = 0x04000;

static const uint32_t CODEC_NONE  = 0x00000000;
static const uint32_t CODEC_FPZIP = 0x000f7217;
static const uint32_t CODEC_ZIP   = 0x00000217;

// ── Public API ───────────────────────────────────────────────────────────────

@implementation DTTensorDecoder

+ (nullable NSData *)decodeFloatBlob:(NSData *)data
                             typeCol:(int64_t)typeCol
                            datatype:(int64_t)datatype
                        elementCount:(NSUInteger)elementCount {
    if (!data || data.length == 0 || elementCount == 0) return nil;

    int32_t  elemType = (int32_t)(datatype & 0xFFFFFFFF);
    uint32_t codecId  = (uint32_t)((typeCol >> 32) & 0xFFFFFFFF);
    if (elemType != CCV_32F) return nil;   // audio is Float32; nothing else is expected

    const size_t wanted = (size_t)elementCount * sizeof(float);

    if (codecId == CODEC_FPZIP) {
        // Allocate from the caller's expected count rather than from fpzip's
        // return value: fpzip_read reports bytes read from the *compressed*
        // stream, so sizing the output by it would silently truncate. A short
        // decode has to fail loudly — truncated audio plays as noise.
        FPZ *fpz = fpzip_read_from_buffer(data.bytes);
        if (!fpz) return nil;
        if (!fpzip_read_header(fpz)) { fpzip_read_close(fpz); return nil; }

        size_t headerCount = (size_t)fpz->nx * fpz->ny * fpz->nz * fpz->nf;
        if (headerCount != (size_t)elementCount) { fpzip_read_close(fpz); return nil; }

        NSMutableData *out = [NSMutableData dataWithLength:wanted];
        size_t read = fpzip_read(fpz, out.mutableBytes);
        fpzip_read_close(fpz);
        return read == 0 ? nil : out;
    }

    if (codecId == CODEC_ZIP) {
        NSMutableData *out = [NSMutableData dataWithLength:wanted];
        uLongf outLen = (uLongf)wanted;
        if (uncompress((Bytef *)out.mutableBytes, &outLen,
                       (const Bytef *)data.bytes, (uLong)data.length) != Z_OK) return nil;
        if (outLen != wanted) return nil;
        return out;
    }

    if (codecId == CODEC_NONE) {
        if (data.length < wanted) return nil;
        return [data subdataWithRange:NSMakeRange(0, wanted)];
    }

    return nil;
}

@end

// MARK: - AVFoundation exception-safe helpers

extern "C" BOOL DTAppendPixelBufferSafely(AVAssetWriterInputPixelBufferAdaptor *adaptor,
                                           CVPixelBufferRef pixelBuffer,
                                           CMTime presentationTime) {
    @try {
        return [adaptor appendPixelBuffer:pixelBuffer withPresentationTime:presentationTime];
    } @catch (NSException *) {
        return NO;
    }
}
