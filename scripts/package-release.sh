#!/usr/bin/env bash
# GitHub Release에 올릴 압축 파일과 체크섬을 만든다.
#   build/FreeMacStorage.zip
#   build/FreeMacStorage.zip.sha256
# 올리기: gh release create "v$(cat VERSION)" build/FreeMacStorage.zip build/FreeMacStorage.zip.sha256
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh

ZIP="build/FreeMacStorage.zip"
rm -f "$ZIP" "$ZIP.sha256"
ditto -c -k --keepParent "build/Free Mac Storage.app" "$ZIP"
(cd build && shasum -a 256 FreeMacStorage.zip > FreeMacStorage.zip.sha256)
echo "만들어짐: $(pwd)/$ZIP"
cat "$ZIP.sha256"
