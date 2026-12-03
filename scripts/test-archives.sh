#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app=Sources/WireGuardApp
archive="$app/ZipArchive"
minizip="$archive/3rdparty/minizip"
for source in "$minizip"/{ioapi,zip,unzip}.c "$archive/ArchiveCodec.c" "$archive/3rdparty/zstd/zstd.c"; do
    xcrun clang -c "$source" -o "$work/$(basename "$source" .c).o"
done
printf '#include "ArchiveCodec.h"\n#include "zip.h"\n#include "unzip.h"\n' > "$work/test.h"
xcrun swiftc -parse-as-library -module-cache-path "$work/modules" -import-objc-header "$work/test.h" \
    -I "$archive" -I "$minizip" -lz -larchive -lbz2 -llzma "$work"/*.o \
    "$app/WireGuardAppError.swift" "$archive/ZipArchive.swift" Tests/Archives/ArchiveTests.swift -o "$work/archive-test"
python3 Tests/Archives/interoperability.py prepare "$work"
"$work/archive-test" "$work"
python3 Tests/Archives/interoperability.py verify "$work"
