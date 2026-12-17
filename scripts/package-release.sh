#!/bin/bash
# 배포용 맥 앱 압축 파일을 만든다.
#
#   scripts/package-release.sh           Support/Info.plist 버전으로
#   scripts/package-release.sh v0.9.0    태그와 앱 버전이 같은지 확인하고 (Release 워크플로가 쓴다)
#
# 결과: build/release/Engram-<버전>-mac-<아키텍처>.zip 과 SHA256SUMS.txt
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Support/Info.plist)"
# 사전 릴리스(예: 1.0.0-rc.1)는 EngramVersionLabel 에 적는다. CFBundleShortVersionString 은 숫자와 점만 된다.
LABEL="$(/usr/libexec/PlistBuddy -c 'Print :EngramVersionLabel' Support/Info.plist 2>/dev/null || true)"
case "$LABEL" in "$VERSION"|"$VERSION"-*) ;; "") LABEL="$VERSION" ;; *)
  echo "EngramVersionLabel $LABEL 이 앱 버전 $VERSION 으로 시작하지 않아요." >&2; exit 1 ;;
esac
if [ -n "${1:-}" ] && [ "${1#v}" != "$LABEL" ]; then
  echo "태그 $1 와 앱 버전 $LABEL 이 달라요. Support/Info.plist 와 iPad/project.yml 버전을 먼저 올려 주세요." >&2
  exit 1
fi

./build.sh

APP="build/Engram.app"
ARCH="$(lipo -archs "$APP/Contents/MacOS/Engram" | tr ' ' '-')"
OUT="build/release"
ZIP="$OUT/Engram-$LABEL-mac-$ARCH.zip"
rm -rf "$OUT"
mkdir -p "$OUT"

codesign --verify --deep --strict "$APP"
# ditto 로 묶어야 서명과 확장 속성이 그대로 간다
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
(cd "$OUT" && shasum -a 256 ./*.zip | sed 's#\./##' > SHA256SUMS.txt)

echo "✓ $ZIP ($(du -h "$ZIP" | cut -f1), 버전 $LABEL ($BUILD), $ARCH)"
cat "$OUT/SHA256SUMS.txt"
