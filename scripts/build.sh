#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/fetch-sparkle.sh
SPARKLE="$PWD/build/dependencies/Sparkle-2.9.6"
APP="$PWD/build/醒着.app"
HELPER="$APP/Contents/Library/HelperTools/AwakeHelper"
LEGACY="$APP/Contents/Library/LaunchServices/local.xingzhe.awake.legacy"
FRAMEWORKS="$APP/Contents/Frameworks"
SLICES="$PWD/build/slices"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchDaemons" \
    "$(dirname "$HELPER")" "$(dirname "$LEGACY")" "$FRAMEWORKS" build/cache
SDK="$(xcrun --sdk macosx --show-sdk-path)"
MINIMUM="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Resources/Info.plist)"
COMMON=(-swift-version 5 -sdk "$SDK" -module-cache-path "$PWD/build/cache")
# Only run tests on the build host. Cross-compilation never requires Rosetta.
HOST_ARCH="$(uname -m)"
HOST_VERSION="$(sw_vers -productVersion)"
FLAGS=("${COMMON[@]}" -target "$HOST_ARCH-apple-macos$HOST_VERSION")
xcrun swiftc "${FLAGS[@]}" Sources/Shared/RecoveryEngine.swift Sources/Shared/Diagnostics.swift Sources/Shared/ServiceTiming.swift Tests/main.swift -o build/RecoveryTests
build/RecoveryTests
xcrun swiftc "${FLAGS[@]}" Sources/Shared/RecoveryEngine.swift Sources/Shared/Diagnostics.swift Sources/Shared/ServiceTiming.swift Sources/Shared/SleepStateReader.swift Tests/PowerState/main.swift -o build/PowerStateTests
build/PowerStateTests
xcrun swiftc "${FLAGS[@]}" Sources/Shared/*.swift Sources/App/ServiceClient.swift Tests/ServiceClient/main.swift -framework Security -o build/ServiceClientTests
build/ServiceClientTests
if [[ "$EUID" -ne 0 && "${HOST_VERSION%%.*}" -ge 11 ]]; then
    xcrun swiftc "${COMMON[@]}" -target "$HOST_ARCH-apple-macos11.0" \
        Sources/Shared/*.swift Sources/Legacy/LegacyListener.swift Tests/LegacyTransport/main.swift \
        -framework Security -o build/LegacyTransportTests
    codesign --force --sign - build/LegacyTransportTests
    build/LegacyTransportTests
else
    echo 'SKIP: legacy XPC tests require a non-root user on macOS 11 or later.'
fi
xcrun swiftc "${FLAGS[@]}" Sources/Shared/UpdatePreparation.swift Tests/Updates/main.swift -o build/UpdateTests
build/UpdateTests
xcrun swiftc "${FLAGS[@]}" Sources/Shared/WakeOnceSession.swift Tests/WakeOnce/main.swift -o build/WakeOnceTests
build/WakeOnceTests
python3 scripts/test-wake-once-integration.py

plutil -lint Resources/LegacyInfo.plist Resources/LegacyLaunchd.plist
HELPER_FLAGS=(-framework Foundation -framework Security -framework SystemConfiguration)
for arch in x86_64 arm64; do
    slice="$SLICES/$arch"
    mkdir -p "$slice"
    minimum="$MINIMUM"
    if [[ "$arch" == arm64 && "${MINIMUM%%.*}" -lt 11 ]]; then minimum=11.0; fi
    xcrun swiftc "${COMMON[@]}" -target "$arch-apple-macos$minimum" Sources/Shared/*.swift Sources/App/*.swift \
        -framework AppKit -framework ServiceManagement -framework Security -framework IOKit \
        -F "$SPARKLE" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$slice/Awake"
    # Each privileged executable has its own minimum OS and registration method.
    xcrun swiftc "${COMMON[@]}" -target "$arch-apple-macos13.0" Sources/Shared/*.swift Sources/Helper/*.swift \
        "${HELPER_FLAGS[@]}" -o "$slice/AwakeHelper"
    xcrun swiftc "${COMMON[@]}" -target "$arch-apple-macos11.0" -D LEGACY_HELPER \
        Sources/Shared/*.swift Sources/Helper/*.swift Sources/Legacy/*.swift "${HELPER_FLAGS[@]}" \
        -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Resources/LegacyInfo.plist \
        -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __launchd_plist -Xlinker Resources/LegacyLaunchd.plist \
        -o "$slice/LegacyHelper"
done
xcrun lipo -create "$SLICES/x86_64/Awake" "$SLICES/arm64/Awake" -output "$APP/Contents/MacOS/Awake"
xcrun lipo -create "$SLICES/x86_64/AwakeHelper" "$SLICES/arm64/AwakeHelper" -output "$HELPER"
xcrun lipo -create "$SLICES/x86_64/LegacyHelper" "$SLICES/arm64/LegacyHelper" -output "$LEGACY"
ditto "$SPARKLE/Sparkle.framework" "$FRAMEWORKS/Sparkle.framework"
# Intel Macs before 10.14.4 need Swift in the app. Newer systems look in
# /usr/lib/swift first. Both helpers run on systems with their own runtime.
xcrun swift-stdlib-tool --copy --scan-executable "$SLICES/x86_64/Awake" \
    --platform macosx --destination "$FRAMEWORKS"
cp "$SPARKLE/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"
cp README.md README.zh-CN.md LICENSE NOTICE CHANGELOG.md THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/local.xingzhe.awake.helper.plist "$APP/Contents/Library/LaunchDaemons/"
python3 scripts/verify-universal.py "$APP"
if [[ -n "${CODE_SIGN_IDENTITY:-}" ]]; then
    bash scripts/sign-app.sh "$APP"
else
    for library in "$FRAMEWORKS"/libswift*.dylib; do
        if [[ -f "$library" ]]; then codesign --force --sign - "$library"; fi
    done
    codesign --force --sign - --identifier local.xingzhe.awake.helper "$HELPER"
    codesign --force --sign - --identifier local.xingzhe.awake.legacy "$LEGACY"
    codesign --force --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"
plutil -lint "$APP/Contents/Info.plist" "$APP/Contents/Library/LaunchDaemons/local.xingzhe.awake.helper.plist"
printf 'Built: %s\n' "$APP"
