#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for mode in debug release; do
    flags=(-O0)
    if [[ $mode == release ]]; then flags=(-O2 -DNDEBUG); fi
    for rng in system failure; do
        args=()
        if [[ $rng == failure ]]; then args=(-DCCRandomGenerateBytes=test_random -DTEST_RANDOM_FAILURE); fi
        xcrun clang -Wall -Werror "${flags[@]}" ${args[@]+"${args[@]}"} -ISources/WireGuardKitC \
            Tests/Security/keys.c Sources/WireGuardKitC/x25519.c -o "$work/check"
        "$work/check"
    done
done
