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

# 나이스 인증키 (선택): 넣어 두면 사용자가 키를 따로 받지 않아도 학교 시험 일정을 가져온다.
# 저장소에는 두지 않고 빌드할 때만 넣는다:  ENGRAM_NEIS_KEY=발급받은키 ./build.sh
if [ -n "${ENGRAM_NEIS_KEY:-}" ]; then
  /usr/libexec/PlistBuddy -c "Add :EngramNEISKey string $ENGRAM_NEIS_KEY" "$APP/Contents/Info.plist"
  echo "  나이스 인증키를 넣었어요"
fi

# ── 서명 ─────────────────────────────────────────────────────────────
# 기본: ad-hoc 서명 (iCloud 동기화 꺼짐).
# iCloud 동기화를 쓰려면 Apple 개발자 계정으로 서명한다 (README 'iCloud 설정'):
#   ENGRAM_TEAM_ID=ABCDE12345 \
#   ENGRAM_SIGN_IDENTITY="Apple Development: 이름 (XXXXXXXXXX)" \
#   ENGRAM_ICLOUD_CONTAINER=iCloud.com.theprofessor.engram \
#   ENGRAM_PROVISIONING_PROFILE=~/Downloads/Engram_Mac.provisionprofile \
#   ./build.sh
if [ -n "${ENGRAM_SIGN_IDENTITY:-}" ] && [ -n "${ENGRAM_ICLOUD_CONTAINER:-}" ]; then
  : "${ENGRAM_TEAM_ID:?ENGRAM_TEAM_ID 가 필요해요}"
  : "${ENGRAM_PROVISIONING_PROFILE:?ENGRAM_PROVISIONING_PROFILE 이 필요해요 (iCloud 는 프로비저닝 프로파일이 있어야 켜져요)}"
  BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
  case "$ENGRAM_SIGN_IDENTITY" in
    "Developer ID"*) ICLOUD_ENV="Production" ;;
    *) ICLOUD_ENV="${ENGRAM_ICLOUD_ENV:-Development}" ;;
  esac
  /usr/libexec/PlistBuddy -c "Add :EngramICloudContainer string $ENGRAM_ICLOUD_CONTAINER" "$APP/Contents/Info.plist"
  cp "$ENGRAM_PROVISIONING_PROFILE" "$APP/Contents/embedded.provisionprofile"
  ENTITLEMENTS="build/Engram.entitlements"
  sed -e "s/__TEAM_ID__/$ENGRAM_TEAM_ID/g" -e "s/__BUNDLE_ID__/$BUNDLE_ID/g" \
      -e "s/__ICLOUD_CONTAINER__/$ENGRAM_ICLOUD_CONTAINER/g" -e "s/__ICLOUD_ENV__/$ICLOUD_ENV/g" \
      Support/Engram.entitlements.template > "$ENTITLEMENTS"
  codesign --force --options runtime --timestamp=none --entitlements "$ENTITLEMENTS" \
    --sign "$ENGRAM_SIGN_IDENTITY" "$APP"
  echo "  서명: $ENGRAM_SIGN_IDENTITY · iCloud: $ENGRAM_ICLOUD_CONTAINER ($ICLOUD_ENV)"
else
  codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "  (ad-hoc 서명 생략)"
fi
echo "✓ $APP"

if [ "${1:-}" = "--run" ]; then
  open "$APP"
fi
