#!/usr/bin/env bash
# Free Mac Storage 설치 스크립트
#
#   curl -fsSL https://raw.githubusercontent.com/99mini/free-mac-storage/main/install.sh | bash
#
# GitHub Releases에서 최신 버전을 받아 체크섬을 확인한 뒤 /Applications 에 설치합니다.
# 특정 버전: curl ... | FMS_VERSION=v0.2.0 bash
set -euo pipefail

REPO="99mini/free-mac-storage"
APP_NAME="Free Mac Storage.app"
BUNDLE_ID="dev.freemacstorage.FreeMacStorage"
ASSET="FreeMacStorage.zip"

if [ -n "${FMS_VERSION:-}" ]; then
    BASE_URL="https://github.com/$REPO/releases/download/$FMS_VERSION"
else
    BASE_URL="https://github.com/$REPO/releases/latest/download"
fi

fail() { echo "오류: $*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "macOS에서만 설치할 수 있습니다."
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 14 ] || fail "macOS 14 (Sonoma) 이상이 필요합니다. 현재: $(sw_vers -productVersion)"

if [ -w /Applications ]; then
    DEST_DIR="/Applications"
else
    DEST_DIR="$HOME/Applications"
    mkdir -p "$DEST_DIR"
fi
DEST="$DEST_DIR/$APP_NAME"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "내려받는 중: $BASE_URL/$ASSET"
curl -fL --progress-bar "$BASE_URL/$ASSET" -o "$TMP/$ASSET" || fail "내려받기에 실패했습니다."
curl -fsSL "$BASE_URL/$ASSET.sha256" -o "$TMP/$ASSET.sha256" || fail "체크섬 파일을 받지 못했습니다."

echo "체크섬 확인 중…"
(cd "$TMP" && shasum -a 256 -c "$ASSET.sha256" >/dev/null) || fail "체크섬이 맞지 않습니다. 파일이 손상되었거나 바뀌었습니다."

ditto -x -k "$TMP/$ASSET" "$TMP/unpacked"
SRC="$TMP/unpacked/$APP_NAME"
[ -d "$SRC" ] || fail "압축 파일 안에 $APP_NAME 이 없습니다."

src_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$SRC/Contents/Info.plist" 2>/dev/null || true)"
[ "$src_id" = "$BUNDLE_ID" ] || fail "예상한 앱이 아닙니다 ($src_id)."
codesign --verify "$SRC" 2>/dev/null || fail "앱 서명 확인에 실패했습니다."

if [ -d "$DEST" ]; then
    # 같은 앱일 때만 교체한다.
    dest_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist" 2>/dev/null || true)"
    [ "$dest_id" = "$BUNDLE_ID" ] || fail "$DEST 에 다른 앱이 있습니다 ($dest_id). 설치를 중단합니다."
    # 실행 중일 때만 종료를 요청한다 (앱의 "업데이트" 버튼은 앱을 먼저 끝낸 뒤 이 스크립트를 실행한다).
    if pgrep -xq FreeMacStorage; then
        osascript -e 'quit app "Free Mac Storage"' >/dev/null 2>&1 || true
        sleep 1
    fi
    rm -rf "$DEST"
fi

ditto "$SRC" "$DEST"
# curl로 받은 파일에는 보통 격리 표시가 없지만, 혹시 남아 있으면 지운다.
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST/Contents/Info.plist")"
echo ""
echo "설치 완료: $DEST (v$version)"
echo "실행: open \"$DEST\""
