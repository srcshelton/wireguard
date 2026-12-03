#!/bin/bash
# SPDX-License-Identifier: MIT
# Link the candidate Go bridge. All provider operations are intercepted by the test double.
set -euo pipefail
cd "$(dirname "$0")/.."
archive=$1
target=$2
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
c=Sources/WireGuardKitC
for src in "$c"/{key,x25519}.c; do
    xcrun --sdk macosx clang -target "$target" -c "$src" -o "$work/$(basename "$src" .c).o"
done
printf '#include "WireGuardKitC.h"\n#include "wireguard.h"\n' > "$work/test.h"
xcrun --sdk macosx swiftc -target "$target" -parse-as-library -module-cache-path "$work/modules" \
    -import-objc-header "$work/test.h" -I "$c" -I Sources/WireGuardKitGo \
    Sources/WireGuardKit/*.swift Tests/Adapter/RecoveryTests.swift \
    "$work"/*.o "$archive" -framework Security -lresolv -o "$work/test-adapter"
"$work/test-adapter"
