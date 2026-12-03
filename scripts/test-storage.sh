#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
kit=Sources/WireGuardKit
c=Sources/WireGuardKitC
app=Sources/WireGuardApp
bundle="$work/StorageTests.app/Contents"
mkdir -p "$bundle/MacOS"
cat > "$bundle/Info.plist" <<'PLIST'
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.example.wireguard.storage-test</string>
<key>CFBundleExecutable</key><string>StorageTests</string></dict></plist>
PLIST
for src in "$c"/{x25519,key}.c; do
    xcrun clang -c "$src" -o "$work/$(basename "$src" .c).o"
done
printf '#include "key.h"\n#include "x25519.h"\n#include "dns_domain.h"\n' > "$work/test.h"
xcrun swiftc -parse-as-library -module-cache-path "$work/modules" \
    -import-objc-header "$work/test.h" -I "$c" \
    "$kit"/{DNSServer,Endpoint,IPAddress+AddrInfo,IPAddressRange,InterfaceConfiguration,PeerConfiguration,PrivateKey,TunnelConfiguration}.swift \
    Sources/Shared/{NotificationToken,FileManager+Extension,Model/{String+ArrayConversion,TunnelConfiguration+WgQuickConfig,NETunnelProviderProtocol+Extension}}.swift \
    "$app"/{LocalizationHelper,WireGuardAppError,Tunnel/{ActivateOnDemandOption,TunnelConfiguration+UapiConfig,TunnelErrors,TunnelStatus,TunnelsManager}}.swift \
    "$app"/UI/{ActivateOnDemandViewModel,TunnelViewModel,ConfigurationEditorDraft}.swift "$app/ZipArchive/ProfileConfigurationReader.swift" Tests/ProfileStorage/StorageTests.swift "$work"/*.o -o "$bundle/MacOS/StorageTests"
"$bundle/MacOS/StorageTests"
