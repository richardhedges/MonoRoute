#!/bin/zsh
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
bundled_blackhole_root="$project_root/ThirdParty/BlackHole"
workspace_blackhole_root="$project_root/../third_party/BlackHole"
if [[ -n "${MONOROUTE_BLACKHOLE_ROOT:-}" ]]; then
    blackhole_root="$MONOROUTE_BLACKHOLE_ROOT"
elif [[ -f "$bundled_blackhole_root/BlackHole/BlackHole.c" ]]; then
    blackhole_root="$bundled_blackhole_root"
else
    blackhole_root="$workspace_blackhole_root"
fi
blackhole_source="$blackhole_root/BlackHole/BlackHole.c"
build_root="$project_root/.build"
app_bundle="$build_root/MonoRoute.app"
driver_bundle="$app_bundle/Contents/Resources/MonoRouteMic.driver"
app_macos="$app_bundle/Contents/MacOS"
app_resources="$app_bundle/Contents/Resources"
sdk_path="$(xcrun --show-sdk-path)"

if [[ ! -f "$blackhole_source" ]]; then
    print -u2 "BlackHole source not found at $blackhole_source"
    print -u2 "Run: git submodule update --init --recursive"
    print -u2 "Or set MONOROUTE_BLACKHOLE_ROOT to an official BlackHole checkout."
    exit 1
fi

rm -rf "$build_root"
mkdir -p \
    "$app_macos" \
    "$driver_bundle/Contents/MacOS" \
    "$driver_bundle/Contents/Resources"

cp "$project_root/App/Info.plist" "$app_bundle/Contents/Info.plist"
cp "$project_root/Driver/Info.plist" \
    "$driver_bundle/Contents/Info.plist"
cp "$blackhole_root/BlackHole/BlackHole.icns" \
    "$driver_bundle/Contents/Resources/BlackHole.icns"
cp "$blackhole_root/LICENSE" \
    "$driver_bundle/Contents/Resources/LICENSE"
cp "$project_root/Installer/install-driver.sh" \
    "$app_resources/install-driver.sh"
cp "$project_root/App/Resources/MonoRoute.icns" \
    "$app_resources/MonoRoute.icns"
chmod +x "$app_resources/install-driver.sh"

common_c_flags=(
    -isysroot "$sdk_path"
    -mmacosx-version-min=15.0
    -arch x86_64
    -arch arm64
    -std=gnu11
    -O2
)

clang \
    "${common_c_flags[@]}" \
    -fblocks \
    -fPIC \
    -bundle \
    -DDEBUG=0 \
    '-DkDriver_Name="MonoRoute Mic"' \
    '-DkPlugIn_BundleID="com.richardhedges.MonoRouteMic"' \
    '-DkPlugIn_Icon="BlackHole.icns"' \
    -DkHas_Driver_Name_Format=false \
    '-DkDevice_Name="MonoRoute Mic"' \
    '-DkDevice2_Name="MonoRoute Mic Sink"' \
    '-DkManufacturer_Name="MonoRoute"' \
    -DkDevice_IsHidden=false \
    -DkDevice_HasInput=true \
    -DkDevice_HasOutput=false \
    -DkDevice2_IsHidden=true \
    -DkDevice2_HasInput=false \
    -DkDevice2_HasOutput=true \
    -DkNumber_Of_Channels=1 \
    -DkSampleRates=48000 \
    -DkCanBeDefaultSystemDevice=false \
    "$blackhole_source" \
    -framework Accelerate \
    -framework CoreAudio \
    -framework CoreFoundation \
    -o "$driver_bundle/Contents/MacOS/MonoRouteMic"

clang \
    "${common_c_flags[@]}" \
    "$project_root/Bridge/MonoRouteBridge.c" \
    -framework AudioToolbox \
    -framework CoreAudio \
    -framework CoreFoundation \
    -o "$app_resources/MonoRouteBridge"

swift_sources=("$project_root"/App/Sources/*.swift)
swiftc \
    -O \
    -parse-as-library \
    -target x86_64-apple-macosx15.0 \
    -module-cache-path "$build_root/module-cache-x86_64" \
    "${swift_sources[@]}" \
    -framework AppKit \
    -framework AudioToolbox \
    -framework CoreAudio \
    -framework ServiceManagement \
    -o "$build_root/MonoRoute.x86_64"
swiftc \
    -O \
    -parse-as-library \
    -target arm64-apple-macosx15.0 \
    -module-cache-path "$build_root/module-cache-arm64" \
    "${swift_sources[@]}" \
    -framework AppKit \
    -framework AudioToolbox \
    -framework CoreAudio \
    -framework ServiceManagement \
    -o "$build_root/MonoRoute.arm64"
lipo -create \
    "$build_root/MonoRoute.x86_64" \
    "$build_root/MonoRoute.arm64" \
    -output "$app_macos/MonoRoute"

codesign --force --deep --sign - "$driver_bundle"
codesign --force --deep --sign - "$app_bundle"

"$project_root/Tests/invariants.sh"

print "Built universal application:"
print "  $app_bundle"
