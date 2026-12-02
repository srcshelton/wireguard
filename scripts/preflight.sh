#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
uname -sm
go version
git rev-parse HEAD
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
observe systemextensionsctl list
observe profiles status -type enrollment
security find-identity -v -p codesigning | awk '
    /"Apple Development:/ { development++ }
    /"Apple Distribution:/ { distribution++ }
    /"Developer ID Application:/ { direct++ }
    /valid identities found/ { print }
    END { printf "Apple Development: %d, Apple Distribution: %d, Developer ID Application: %d\n", development, distribution, direct }'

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
