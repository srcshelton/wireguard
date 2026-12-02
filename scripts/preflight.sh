#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
uname -sm
go version
git rev-parse HEAD
# Icon Composer needs an embedded copy of the shared vector.
assets=Sources/WireGuardApp/Resources
cmp "$assets/Identity.xcassets/WireGuardDragon.imageset/WireGuardDragon.svg" \
    "$assets/WireGuard.icon/Assets/Dragon.svg"
if [[ "$(uname -s)" != Darwin ]]; then exit 0; fi
sw_vers
xcodebuild -version
for platform in macosx iphoneos iphonesimulator; do
    echo "$platform SDK $(xcrun --sdk "$platform" --show-sdk-version)"
done
swift package dump-package >/dev/null
# Each observation may be unavailable on a VM or restricted worker.
observe() {
    if ! "$@"; then echo "Unavailable: $*"; fi
}
observe csrutil status
observe csrutil authenticated-root status
observe spctl --status
# Report system extensions separately from packet-tunnel app extensions.
observe systemextensionsctl list
point=$(/usr/libexec/PlistBuddy -c 'Print :NSExtension:NSExtensionPointIdentifier' Sources/WireGuardNetworkExtension/Info.plist)
echo "Application extension point: $point"
if registered=$(pluginkit -m -A -v -p "$point" 2>/dev/null); then
    printf '%s\n' "$registered" | awk '/^[[:space:]+!-]*[a-zA-Z0-9_-]+[.]/ {n++} END {printf "Registered packet tunnel app extensions: %d\n", n}'
else
    echo "Packet tunnel app extension inventory unavailable"
fi
observe profiles status -type enrollment
if ! security find-identity -v -p codesigning | awk '
    /"Apple Development:/ { development++ }
    /"Apple Distribution:/ { distribution++ }
    /"Developer ID Application:/ { direct++ }
    /valid identities found/ { print }
    END { printf "Apple Development: %d, Apple Distribution: %d, Developer ID Application: %d\n", development, distribution, direct }'; then echo "Signing identity inventory unavailable"; fi

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
xcrun clang -Wall -Werror scripts/check-utun.c -o "$scratch/probe"
if "$scratch/probe"; then
    echo "Darwin utun control registered. Creating an interface is exercised by test-network."
else
    echo "Darwin utun control lookup unavailable."
fi
if sudo -n true 2>/dev/null; then echo "Noninteractive sudo available"; else echo "Noninteractive sudo unavailable"; fi
echo "Unattended packet-tunnel approval: unavailable in the credential-free hosted workflow; no approved profile or managed configuration supplied."
