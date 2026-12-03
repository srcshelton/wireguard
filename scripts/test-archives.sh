#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app=Sources/WireGuardApp
archive="$app/ZipArchive"
kit=Sources/WireGuardKit
c=Sources/WireGuardKitC
minizip="$archive/3rdparty/minizip"
for source in "$c"/{x25519,key}.c "$minizip"/{ioapi,zip,unzip}.c "$archive/ArchiveCodec.c" "$archive/3rdparty/zstd/zstd.c"; do
    xcrun clang -c "$source" -o "$work/$(basename "$source" .c).o"
done
printf '#include "key.h"\n#include "x25519.h"\n#include "dns_domain.h"\n#include "ArchiveCodec.h"\n#include "zip.h"\n#include "unzip.h"\n' > "$work/test.h"
xcrun swiftc -parse-as-library -module-cache-path "$work/modules" -import-objc-header "$work/test.h" \
    -I "$archive" -I "$minizip" -I "$c" -lz -larchive -lbz2 -llzma "$work"/*.o \
    "$kit"/{DNSServer,Endpoint,IPAddress+AddrInfo,IPAddressRange,InterfaceConfiguration,PeerConfiguration,PrivateKey,TunnelConfiguration}.swift \
    Sources/Shared/Model/{String+ArrayConversion,TunnelConfiguration+WgQuickConfig}.swift \
    "$app/WireGuardAppError.swift" "$archive"/{ZipArchive,TunnelArchiveImporter,TunnelArchiveExporter,ProfileConfigurationReader}.swift \
    Tests/Archives/ArchiveTests.swift -o "$work/archive-test"
python3 Tests/Archives/interoperability.py prepare "$work"
"$work/archive-test" "$work"
python3 Tests/Archives/interoperability.py verify "$work"
