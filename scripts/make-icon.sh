#!/usr/bin/env bash
# scripts/make-icon.swift 로 그린 그림에서 Resources/AppIcon.icns 를 만든다.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET" Resources

swift scripts/make-icon.swift "$WORK/icon-1024.png"

for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
cp "$WORK/icon-1024.png" Resources/AppIcon-1024.png
echo "만들어짐: Resources/AppIcon.icns"
