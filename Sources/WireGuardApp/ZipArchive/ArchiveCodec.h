// SPDX-License-Identifier: MIT
#ifndef WG_ARCHIVE_CODEC_H
#define WG_ARCHIVE_CODEC_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "3rdparty/minizip/unzip.h"
#include "3rdparty/libarchive/archive.h"
#include "3rdparty/libarchive/archive_entry.h"

// Open a duplicate of an already vetted descriptor. minizip owns the duplicate.
unzFile wg_unzip_open_fd(int fd);

typedef enum { WG_GZIP, WG_BZIP2, WG_XZ, WG_ZSTD } wg_archive_codec;

// On success the caller owns *output and must free it.
bool wg_archive_transform(wg_archive_codec codec, bool compress, const uint8_t *input, size_t input_size,
                          size_t limit, uint8_t **output, size_t *output_size);

#endif
