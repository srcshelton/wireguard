#!/bin/bash
# SPDX-License-Identifier: MIT
# Exercise Apple's actual settings objects without installing a VPN or changing routes.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/wireguard-dns.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
kit=Sources/WireGuardKit
c=Sources/WireGuardKitC
highlighter=Sources/WireGuardApp/UI/macOS/View
for file in "$c"/{key,x25519}.c "$highlighter"/highlighter.c; do
    xcrun --sdk macosx clang -c "$file" -o "$work/$(basename "$file" .c).o"
done
cat > "$work/test.h" <<'HEADER'
#include <sys/types.h>
#include "key.h"
#include "x25519.h"
#include "dns_domain.h"
#include "highlighter.h"
HEADER
xcrun --sdk macosx swiftc -parse-as-library -module-cache-path "$work/modules" \
    -import-objc-header "$work/test.h" -I "$c" -I "$highlighter" \
    "$kit"/{Array+ConcurrentMap,DNSResolver,DNSServer,Endpoint,IPAddress+AddrInfo,IPAddressRange,InterfaceConfiguration,PacketTunnelSettingsGenerator,PeerConfiguration,PrivateKey,TunnelConfiguration}.swift \
    Sources/Shared/Model/{String+ArrayConversion,TunnelConfiguration+WgQuickConfig}.swift \
    Sources/WireGuardApp/{LocalizationHelper,Tunnel/TunnelConfiguration+UapiConfig,UI/TunnelViewModel,UI/SourceTextEditor}.swift \
    Tests/SplitDNS/SettingsTests.swift "$work"/*.o -o "$work/test-dns"
"$work/test-dns"
