#!/bin/bash
# Run against the credential-free preview installed on a disposable simulator.
set -eu
cd "$(dirname "$0")/.."
target=${1:?pass macos or a booted disposable simulator UUID}
if [[ $target == macos ]]; then
    [[ -d .build/apple/preview/WireGuard.app ]]
    destination="platform=macOS,arch=$(uname -m)"
    sdk=macosx
else
    xcrun simctl get_app_container "$target" org.example.wireguard.preview app >/dev/null
    destination="platform=iOS Simulator,id=$target"
    sdk=iphonesimulator
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcodebuild test -project Tests/Interface/Interface.xcodeproj -scheme Interface \
    -sdk "$sdk" -destination "$destination" -parallel-testing-enabled NO \
    -derivedDataPath ".build/interface-tests/$sdk" -resultBundlePath "$work/interface.xcresult" \
    -test-timeouts-enabled YES -maximum-test-execution-time-allowance 120
