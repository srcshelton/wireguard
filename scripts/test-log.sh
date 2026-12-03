#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
logger=Sources/Shared/Logging
xcrun clang -Wall -Werror Tests/ActivityLog/CommitState.c -o "$work/commit-state"
"$work/commit-state" "$work/wrapped-ring"
xcrun clang -Wall -Werror -c "$logger/ringlogger.c" -o "$work/ringlogger.o"
xcrun clang -Wall -Werror Tests/ActivityLog/ClearLog.c "$work/ringlogger.o" -o "$work/clear-log"
"$work/clear-log" "$work/clear-ring" "$work/export.txt"
xcrun swiftc -parse-as-library -module-cache-path "$work/modules" -import-objc-header "$logger/ringlogger.h" \
    Sources/WireGuardApp/UI/{ActivityLogAvailability,LogViewHelper}.swift Tests/ActivityLog/AvailabilityTests.swift \
    "$work/ringlogger.o" -o "$work/test-log"
"$work/test-log"
