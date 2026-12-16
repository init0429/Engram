#!/bin/bash
# Engram.app 빌드: ./build.sh        (빌드만)
#                  ./build.sh --run  (빌드 후 실행)
set -euo pipefail
cd "$(dirname "$0")"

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
