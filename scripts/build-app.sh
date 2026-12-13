#!/usr/bin/env bash
# 릴리스 빌드 후 "build/Free Mac Storage.app" 번들을 만든다.
# Apple Silicon과 Intel 모두에서 실행되는 universal 바이너리로 빌드한다.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(cat VERSION)"
APP="build/Free Mac Storage.app"
ARCHS=(--arch arm64 --arch x86_64)

swift build -c release --product FreeMacStorage "${ARCHS[@]}"
BIN_DIR="$(swift build -c release "${ARCHS[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/FreeMacStorage" "$APP/Contents/MacOS/FreeMacStorage"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Free Mac Storage</string>
    <key>CFBundleDisplayName</key><string>Free Mac Storage</string>
    <key>CFBundleIdentifier</key><string>dev.freemacstorage.FreeMacStorage</string>
    <key>CFBundleExecutable</key><string>FreeMacStorage</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSRemovableVolumesUsageDescription</key><string>외장 디스크에서 큰 파일과 오래된 파일을 찾고 정리할 때 사용합니다.</string>
    <key>NSAppleEventsUsageDescription</key><string>휴지통을 비우도록 Finder에게 요청할 때 사용합니다.</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# ad-hoc 서명 (Gatekeeper 공증을 받으려면 Developer ID 서명이 필요)
codesign --force --sign - "$APP"
echo "만들어짐: $(pwd)/$APP"
