#!/bin/bash
# SPDX-License-Identifier: MIT
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macos12.0" -module-cache-path "$work/modules" \
    Sources/WireGuardApp/UI/macOS/MacReleaseCheck.swift Tests/Updates/ReleaseCheck.swift -o "$work/test-updates"
"$work/test-updates"
