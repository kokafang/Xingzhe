#!/bin/bash
set -euo pipefail
APP="${1:?Usage: sign-app.sh app-path}"
: "${CODE_SIGN_IDENTITY:?Set a Developer ID Application signing identity}"
SIGN=(--force --sign "$CODE_SIGN_IDENTITY" --options runtime --timestamp)
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
codesign "${SIGN[@]}" "$FRAMEWORK/Versions/B/XPCServices/Installer.xpc"
codesign "${SIGN[@]}" --preserve-metadata=entitlements "$FRAMEWORK/Versions/B/XPCServices/Downloader.xpc"
codesign "${SIGN[@]}" "$FRAMEWORK/Versions/B/Autoupdate"
codesign "${SIGN[@]}" "$FRAMEWORK/Versions/B/Updater.app"
codesign "${SIGN[@]}" "$FRAMEWORK"
for library in "$APP/Contents/Frameworks"/libswift*.dylib; do
    if [[ -f "$library" ]]; then codesign "${SIGN[@]}" "$library"; fi
done
codesign "${SIGN[@]}" --identifier local.xingzhe.awake.helper "$APP/Contents/Library/HelperTools/AwakeHelper"
codesign "${SIGN[@]}" --identifier local.xingzhe.awake.legacy "$APP/Contents/Library/LaunchServices/local.xingzhe.awake.legacy"
codesign "${SIGN[@]}" "$APP"
codesign --verify --deep --strict "$APP"
# A valid signature is insufficient if the two SMJobBless requirements
# identify different builds or signing teams. Check each signed slice.
LEGACY_ID=local.xingzhe.awake.legacy
APP_REQ="$(/usr/libexec/PlistBuddy -c 'Print :SMAuthorizedClients:0' Resources/LegacyInfo.plist)"
HELPER_REQ="$(/usr/libexec/PlistBuddy -c "Print :SMPrivilegedExecutables:$LEGACY_ID" "$APP/Contents/Info.plist")"
codesign --verify --strict --all-architectures -R="$APP_REQ" "$APP"
codesign --verify --strict --all-architectures -R="$HELPER_REQ" "$APP/Contents/Library/LaunchServices/$LEGACY_ID"
DETAILS="$(codesign -d --verbose=4 "$APP" 2>&1)"
[[ "$DETAILS" == *"Authority=Developer ID Application:"* && "$DETAILS" == *"runtime"* && "$DETAILS" == *"Timestamp="* ]] || {
    echo 'Release requires Developer ID Application, hardened runtime, and secure timestamp.' >&2
    exit 1
}
