#!/bin/bash
# Exercise a disposable macOS preview copy or an explicit simulator.
set -eu
cd "$(dirname "$0")/.."
target=${1:?pass macos, macos-legacy or a booted disposable simulator UUID}
allowance=120
work=$(mktemp -d)
work=$(cd "$work" && pwd -P)
fixture_id=
cleanup() {
    if [[ -n $fixture_id ]]; then
        # An interrupted XCTest runner can leave its private copy running.
        while read -r pid executable; do
            if [[ $executable == "$fixture/Contents/MacOS/WireGuard" ]]; then
                kill -TERM "$pid" 2>/dev/null || true
            fi
        done < <(ps -axo pid=,comm=)
        defaults delete "$fixture_id" >/dev/null 2>&1 || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if [[ $target == macos || $target == macos-legacy ]]; then
    profile=preview
    if [[ $target == macos-legacy ]]; then profile=legacy-preview; fi
    preview=".build/apple/$profile/WireGuard.app"
    codesign --verify --deep --strict "$preview"
    if [[ $(plutil -extract CFBundleIdentifier raw "$preview/Contents/Info.plist") != org.example.wireguard.preview ||
          -e "$preview/Contents/PlugIns/WireGuardNetworkExtension.appex" ||
          -e "$preview/Contents/Library/LoginItems/WireGuardLoginItemHelper.app" ]]; then
        echo "Expected a provider-free development preview at $preview" >&2
        exit 1
    fi
    fixture="$work/WireGuard.app"
    fixture_id="org.example.wireguard.uitest.$(uuidgen)"
    ditto "$preview" "$fixture"
    plutil -replace CFBundleIdentifier -string "$fixture_id" "$fixture/Contents/Info.plist"
    codesign --force --sign - --timestamp=none "$fixture"
    codesign --verify --strict "$fixture"
    export TEST_RUNNER_WIREGUARD_UI_TEST_APP="$fixture"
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
status=0
xcodebuild test -project Tests/Interface/Interface.xcodeproj -scheme Interface \
    -sdk "$sdk" -destination "$destination" -parallel-testing-enabled NO \
    -derivedDataPath ".build/interface-tests/$sdk" -resultBundlePath "$work/interface.xcresult" \
    -test-timeouts-enabled YES -default-test-execution-time-allowance "$allowance" \
    -maximum-test-execution-time-allowance "$allowance" || status=$?
if [[ -d $work/interface.xcresult ]]; then
    xcrun xcresulttool get test-results summary --path "$work/interface.xcresult" > "$work/summary.json"
    python3 - "$work/summary.json" <<'PY'
import json
import os
import sys

with open(sys.argv[1]) as stream:
    results = json.load(stream)
for item in results["devicesAndConfigurations"]:
    device = item["device"]
    summary = (f'{device["modelName"]} ({device["platform"]} {device["osVersion"]}): '
               f'{item["passedTests"]} passed, {item["failedTests"]} failed, '
               f'{item["skippedTests"]} skipped.')
    print(summary)
    if path := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(path, "a") as stream:
            print(summary, file=stream)
if not results["totalTestCount"] or results["skippedTests"]:
    sys.exit("The complete interface suite did not execute on this destination.")
PY
fi
exit "$status"
