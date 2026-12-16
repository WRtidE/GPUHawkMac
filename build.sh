#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="build/GPUHawk.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/GPUHawk.iconset
cp Info.plist "$app/Contents/"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
xcrun swift Tools/Icon.swift
iconutil -c icns build/GPUHawk.iconset -o "$app/Contents/Resources/GPUHawk.icns"
for arch in arm64 x86_64; do
    xcrun swiftc -O -whole-module-optimization -target "$arch-apple-macos14.0" Sources/*.swift -o "build/GPUHawk-$arch"
done
xcrun lipo -create build/GPUHawk-arm64 build/GPUHawk-x86_64 -output "$app/Contents/MacOS/GPUHawk"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '%s\n' "$PWD/$app"
