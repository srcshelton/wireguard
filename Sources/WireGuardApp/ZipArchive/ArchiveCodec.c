// SPDX-License-Identifier: MIT
#include "ArchiveCodec.h"
#include "3rdparty/xz/lzma.h"
#include "3rdparty/zstd/zstd.h"
#include <bzlib.h>
#include <limits.h>
#include <stdlib.h>
#include <zlib.h>
#include <unistd.h>

static void *open_duplicate(void *opaque, const void *source, int mode) {
    (void)opaque;
    (void)mode;
    int fd = dup(*(const int *)source);
    if (fd < 0) return NULL;
    FILE *file = fdopen(fd, "rb");
    if (!file) close(fd);
    return file;
}

unzFile wg_unzip_open_fd(int fd) {
    zlib_filefunc64_def io;
    fill_fopen64_filefunc(&io);
    io.zopen64_file = open_duplicate;
    return unzOpen2_64(&fd, &io);
}

enum result { success, too_small, invalid };

static enum result gzip(bool compress, const uint8_t *in, size_t n, uint8_t *out, size_t capacity, size_t *used) {
    z_stream stream = {0};
    int status = compress ? deflateInit2(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 31, 8, Z_DEFAULT_STRATEGY)
                          : inflateInit2(&stream, 31);
    if (status != Z_OK) return invalid;
    stream.next_in = (Bytef *)in;
    stream.avail_in = (uInt)n;
    stream.next_out = out;
    stream.avail_out = (uInt)capacity;
    do {
        status = compress ? deflate(&stream, Z_FINISH) : inflate(&stream, Z_FINISH);
        if (compress || status != Z_STREAM_END || !stream.avail_in) break;
        status = inflateReset(&stream);
    } while (status == Z_OK);
    *used = capacity - stream.avail_out;
    bool complete = status == Z_STREAM_END && !stream.avail_in;
    bool full = !stream.avail_out && (status == Z_OK || status == Z_BUF_ERROR);
    if (compress) deflateEnd(&stream); else inflateEnd(&stream);
    return complete ? success : (full ? too_small : invalid);
}

static enum result bzip2(bool compress, const uint8_t *in, size_t n, uint8_t *out, size_t capacity, size_t *used) {
    if (compress) {
        unsigned int length = (unsigned int)capacity;
        int status = BZ2_bzBuffToBuffCompress((char *)out, &length, (char *)in, (unsigned int)n, 5, 0, 30);
        *used = length;
        return status == BZ_OK ? success : (status == BZ_OUTBUFF_FULL ? too_small : invalid);
    }
    while (n) {
        bz_stream stream = {0};
        if (BZ2_bzDecompressInit(&stream, 0, 0) != BZ_OK) return invalid;
        stream.next_in = (char *)in;
        stream.avail_in = (unsigned int)n;
        stream.next_out = (char *)out + *used;
        stream.avail_out = (unsigned int)(capacity - *used);
        int status = BZ2_bzDecompress(&stream);
        in += n - stream.avail_in;
        n = stream.avail_in;
        *used = capacity - stream.avail_out;
        BZ2_bzDecompressEnd(&stream);
        if (status != BZ_STREAM_END)
            return status == BZ_OK && *used == capacity ? too_small : invalid;
    }
    return success;
}

static enum result transform(wg_archive_codec codec, bool compress, const uint8_t *in, size_t n,
                             uint8_t *out, size_t capacity, size_t *used) {
    switch (codec) {
    case WG_GZIP: return gzip(compress, in, n, out, capacity, used);
    case WG_BZIP2: return bzip2(compress, in, n, out, capacity, used);
    case WG_XZ: {
        uint64_t memory_limit = 64 * 1024 * 1024;
        size_t consumed = 0;
        lzma_ret status = compress
            ? lzma_easy_buffer_encode(3, LZMA_CHECK_CRC64, NULL, in, n, out, used, capacity)
            : lzma_stream_buffer_decode(&memory_limit, LZMA_CONCATENATED, NULL, in, &consumed, n, out, used, capacity);
        return status == LZMA_OK && (compress || consumed == n) ? success : (status == LZMA_BUF_ERROR ? too_small : invalid);
    }
    case WG_ZSTD: {
        if (compress) {
            if (capacity < ZSTD_compressBound(n)) return too_small;
            *used = ZSTD_compress(out, capacity, in, n, 3);
            return ZSTD_isError(*used) ? invalid : success;
        }
        ZSTD_DCtx *ctx = ZSTD_createDCtx();
        if (!ctx) return invalid;
        ZSTD_inBuffer input = { in, n, 0 };
        ZSTD_outBuffer output = { out, capacity, 0 };
        size_t status = ZSTD_DCtx_setParameter(ctx, ZSTD_d_windowLogMax, 25); // 32 MiB
        while (!ZSTD_isError(status) && input.pos < n && output.pos < capacity)
            status = ZSTD_decompressStream(ctx, &output, &input);
        ZSTD_freeDCtx(ctx);
        *used = output.pos;
        if (ZSTD_isError(status)) return invalid;
        return status == 0 && input.pos == n ? success : (output.pos == capacity ? too_small : invalid);
    }
    }
    return invalid;
}

bool wg_archive_transform(wg_archive_codec codec, bool compress, const uint8_t *input, size_t input_size,
                          size_t limit, uint8_t **output, size_t *output_size) {
    if (!input || !input_size || input_size > UINT_MAX || !limit || limit > UINT_MAX) return false;
    size_t size = compress ? input_size + input_size / 100 + 1024 : input_size;
    if (size < 65536) size = 65536;
    if (size > limit) size = limit;
    for (;;) {
        uint8_t *buffer = malloc(size);
        if (!buffer) return false;
        size_t used = 0;
        enum result result = transform(codec, compress, input, input_size, buffer, size, &used);
        if (result == success) {
            *output = buffer;
            *output_size = used;
            return true;
        }
        free(buffer);
        if (result != too_small || size == limit) return false;
        size = size > limit / 2 ? limit : size * 2;
    }
}
