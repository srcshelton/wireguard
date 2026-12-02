#!/bin/bash
# Read-only verification on the target Mac. Works with the Monterey system tools.
set -eu
app=${1:?usage: verify-installed-mac.sh /Applications/WireGuard.app}
sw_vers
uname -m
codesign --verify --deep --strict --verbose=2 "$app"
extension="$app/Contents/PlugIns/WireGuardNetworkExtension.appex"
for item in "$app" "$extension"; do
    plist="$item/Contents/Info.plist"
    identifier=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$plist")
    executable=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$plist")
    printf '%s\n' "$identifier"
    /usr/bin/file "$item/Contents/MacOS/$executable"
    codesign -dvv "$item" 2>&1 | /usr/bin/awk '/^(Identifier|TeamIdentifier|Authority|Signature)=/'
done
