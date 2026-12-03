#!/bin/bash
# SPDX-License-Identifier: MIT
# Exercise Apple's actual settings objects without installing a VPN or changing routes.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/wireguard-dns.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
sdk=macosx
target="$(uname -m)-apple-macos12.0"
if [[ $# -gt 1 ]]; then echo "Usage: $0 [booted-simulator-UDID]" >&2; exit 2; fi
if [[ $# == 1 ]]; then
    sdk=iphonesimulator
    target="$(uname -m)-apple-ios15.0-simulator"
fi
sdk_path=$(xcrun --sdk "$sdk" --show-sdk-path)
kit=Sources/WireGuardKit
c=Sources/WireGuardKitC
highlighter=Sources/WireGuardApp/UI/macOS/View
for file in "$c"/{key,x25519}.c "$highlighter"/highlighter.c; do
    xcrun --sdk "$sdk" clang -target "$target" -isysroot "$sdk_path" -c "$file" -o "$work/$(basename "$file" .c).o"
done
cat > "$work/test.h" <<'HEADER'
#include <sys/types.h>
#include "key.h"
#include "x25519.h"
#include "dns_domain.h"
#include "highlighter.h"
HEADER
xcrun --sdk "$sdk" swiftc -target "$target" -sdk "$sdk_path" -parse-as-library -module-cache-path "$work/modules" \
    -import-objc-header "$work/test.h" -I "$c" -I "$highlighter" \
    "$kit"/{Array+ConcurrentMap,DNSResolver,DNSServer,Endpoint,IPAddress+AddrInfo,IPAddressRange,InterfaceConfiguration,PacketTunnelSettingsGenerator,PeerConfiguration,PrivateKey,TunnelConfiguration}.swift \
    Sources/Shared/Model/{String+ArrayConversion,TunnelConfiguration+WgQuickConfig}.swift \
    Sources/WireGuardApp/{LocalizationHelper,Tunnel/TunnelConfiguration+UapiConfig,UI/TunnelViewModel,UI/SourceTextEditor}.swift \
    Tests/SplitDNS/SettingsTests.swift "$work"/*.o -o "$work/test-dns"
if [[ $# == 1 ]]; then
    xcrun simctl spawn "$1" "$work/test-dns"
else
    "$work/test-dns"
fi
