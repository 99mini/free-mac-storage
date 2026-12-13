#!/usr/bin/env bash
# 릴리스 빌드 후 "build/Free Mac Storage.app" 번들을 만든다.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="0.1.0"
APP="build/Free Mac Storage.app"

swift build -c release --product FreeMacStorage
BIN_DIR="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/FreeMacStorage" "$APP/Contents/MacOS/FreeMacStorage"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Free Mac Storage</string>
    <key>CFBundleDisplayName</key><string>Free Mac Storage</string>
    <key>CFBundleIdentifier</key><string>dev.freemacstorage.FreeMacStorage</string>
    <key>CFBundleExecutable</key><string>FreeMacStorage</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# 로컬 실행용 ad-hoc 서명 (배포하려면 Developer ID 서명과 공증이 필요)
codesign --force --sign - "$APP"
echo "만들어짐: $(pwd)/$APP"
