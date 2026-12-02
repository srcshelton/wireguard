#!/bin/bash
# Run against the credential-free preview installed on a disposable simulator.
set -eu
cd "$(dirname "$0")/.."
target=${1:?pass macos, macos-legacy or a booted disposable simulator UUID}
flags=()
allowance=120
if [[ $target == macos || $target == macos-legacy ]]; then
    profile=preview
    if [[ $target == macos-legacy ]]; then
        profile=legacy-preview
        flags+=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) TEST_LEGACY_PREVIEW')
    fi
    [[ -d .build/apple/$profile/WireGuard.app ]]
    destination="platform=macOS,arch=$(uname -m)"
    sdk=macosx
else
    xcrun simctl get_app_container "$target" org.example.wireguard.preview app >/dev/null
    destination="platform=iOS Simulator,id=$target"
    sdk=iphonesimulator
    # XCTest can spend a minute waiting for a system menu animation callback.
    # Keep individual control assertions bounded while allowing that OS wait.
    allowance=300
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcodebuild test -project Tests/Interface/Interface.xcodeproj -scheme Interface \
    -sdk "$sdk" -destination "$destination" -parallel-testing-enabled NO \
    -derivedDataPath ".build/interface-tests/$sdk" -resultBundlePath "$work/interface.xcresult" \
    ${flags[@]+"${flags[@]}"} -test-timeouts-enabled YES -default-test-execution-time-allowance "$allowance" \
    -maximum-test-execution-time-allowance "$allowance"
