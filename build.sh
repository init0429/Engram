#!/bin/bash
# Engram.app 빌드: ./build.sh        (빌드만)
#                  ./build.sh --run  (빌드 후 실행)
set -euo pipefail
cd "$(dirname "$0")"

# SwiftPM 이 로컬 패키지(Packages/EngramCore)에 새로 생긴 파일을 놓칠 때가 있어서,
# 코어 소스가 빌드 계획보다 새로우면 계획을 다시 만들게 한다.
PLAN=".build/release.yaml"
if [ -f "$PLAN" ] && [ -n "$(find Packages -name '*.swift' -newer "$PLAN" -print -quit)" ]; then
  rm -f "$PLAN"
fi

echo "▸ swift build (release)"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
APP="build/Engram.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Engram" "$APP/Contents/MacOS/Engram"
cp Support/Info.plist "$APP/Contents/Info.plist"
[ -f Support/AppIcon.icns ] && cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "  (ad-hoc 서명 생략)"
echo "✓ $APP"

if [ "${1:-}" = "--run" ]; then
  open "$APP"
fi
