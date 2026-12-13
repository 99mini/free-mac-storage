#!/usr/bin/env bash
# 앱을 빌드해서 /Applications 에 설치한다 (이전 버전은 덮어쓴다).
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="Free Mac Storage.app"
DEST="/Applications/$NAME"

./scripts/build-app.sh

osascript -e 'quit app "Free Mac Storage"' 2>/dev/null || true
if [ -d "$DEST" ]; then
    # 같은 앱(번들 ID)일 때만 교체한다.
    current_id="$(defaults read "$DEST/Contents/Info" CFBundleIdentifier 2>/dev/null || true)"
    if [ "$current_id" != "dev.freemacstorage.FreeMacStorage" ]; then
        echo "$DEST 가 이 앱이 아닙니다 ($current_id). 설치를 중단합니다." >&2
        exit 1
    fi
    rm -rf "$DEST"
fi

ditto "build/$NAME" "$DEST"
echo "설치됨: $DEST"
