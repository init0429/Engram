#!/bin/bash
# 이 맥에 있는 Engram 데이터를 지워서 처음 설치한 것처럼 만든다.
#
#   scripts/reset-data.sh            무엇을 지울지 보여 주고 물어본 다음 휴지통으로 옮긴다
#   scripts/reset-data.sh --dry-run  보여 주기만 한다
#   scripts/reset-data.sh --yes      묻지 않고 바로 옮긴다
#
# 지우는 것 (휴지통의 'Engram 데이터 <시각>' 폴더로 옮겨서 되살릴 수 있다)
#   ~/Library/Application Support/Engram   카드, 복습 기록, 폴더, 변환한 PDF, 백업, 튜토리얼 PDF, 동기화 장부
#   ~/Library/Caches/Engram                변환할 때 쓰는 임시 폴더
#   설정 (defaults 도메인 com.theprofessor.engram)  프로필, 공부 계획, 학교, 나이스 키, 튜토리얼 진행 …
#
# 지우지 않는 것
#   - 앱 자체 (build/Engram.app)
#   - 가져온 원래 PDF 파일과 그 안의 필기(형광펜·펜 주석은 PDF 파일 안에 있다)
#   - iCloud 동기화를 켰었다면 iCloud Drive 의 Engram 폴더
set -euo pipefail

BUNDLE_ID="${ENGRAM_BUNDLE_ID:-com.theprofessor.engram}"
# 테스트할 때만 다른 폴더를 집으로 쓴다
ROOT="${ENGRAM_RESET_HOME:-$HOME}"
APP_NAME="${ENGRAM_APP_NAME:-Engram}"

DRY=0
YES=0
for arg in "$@"; do
  case "$arg" in
    --dry-run|-n) DRY=1 ;;
    --yes|-y) YES=1 ;;
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "모르는 옵션: $arg (--dry-run, --yes)" >&2; exit 2 ;;
  esac
done

PATHS=(
  "$ROOT/Library/Application Support/Engram"
  "$ROOT/Library/Caches/Engram"
)

has_defaults() { defaults read "$BUNDLE_ID" >/dev/null 2>&1; }
running() { pgrep -x "$APP_NAME" >/dev/null 2>&1; }

echo "▸ Engram 데이터"
found=0
for p in "${PATHS[@]}"; do
  if [ -e "$p" ]; then
    echo "  $(du -sh "$p" 2>/dev/null | cut -f1)	$p"
    found=1
  fi
done
if has_defaults; then
  echo "  설정	defaults 도메인 $BUNDLE_ID"
  found=1
fi
if [ "$found" = 0 ]; then
  echo "  지울 데이터가 없어요."
  exit 0
fi

if running; then
  echo "  ! Engram이 켜져 있어요. 켜 둔 채로 지우면 앱이 저장하면서 데이터가 다시 생겨요."
fi

if [ "$DRY" = 1 ]; then
  echo "(--dry-run: 아무것도 바꾸지 않았어요)"
  exit 0
fi

if [ "$YES" != 1 ]; then
  printf "위 데이터를 휴지통으로 옮길까요? 카드와 복습 기록이 모두 사라져요. [y/N] "
  read -r answer
  case "$answer" in
    y|Y|yes|예|네) ;;
    *) echo "그만뒀어요."; exit 1 ;;
  esac
fi

# 켜져 있으면 끈다 (끄면서 저장하니 그 뒤에 옮긴다)
if running; then
  echo "▸ Engram 끄는 중…"
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do
    running || break
    sleep 0.5
  done
  if running; then
    echo "  Engram이 꺼지지 않았어요. 직접 끈 다음 다시 실행해 주세요." >&2
    exit 1
  fi
fi

STAMP="$(date +%Y%m%d-%H%M%S)"
DEST="$ROOT/.Trash/Engram 데이터 $STAMP"
mkdir -p "$DEST"

for p in "${PATHS[@]}"; do
  if [ -e "$p" ]; then
    case "$p" in
      *"Application Support"*) name="Application Support-Engram" ;;
      *) name="Caches-Engram" ;;
    esac
    mv "$p" "$DEST/$name"
    echo "  옮김: $p"
  fi
done

if has_defaults; then
  defaults export "$BUNDLE_ID" "$DEST/$BUNDLE_ID.plist"
  defaults delete "$BUNDLE_ID"
  echo "  지움: 설정 ($BUNDLE_ID, 사본은 휴지통 폴더에)"
fi

cat <<EOF
✓ 휴지통의 '$(basename "$DEST")' 폴더로 옮겼어요. 휴지통을 비우면 완전히 사라져요.
  다음에 Engram을 켜면 처음 설치한 것처럼 설문과 튜토리얼부터 시작해요.
  공부 알림을 켜 뒀었다면 다음에 앱을 켤 때 꺼진 설정에 맞춰 알림도 지워져요.

되살리려면 (Engram을 끈 상태에서):
  mv "$DEST/Application Support-Engram" "$ROOT/Library/Application Support/Engram"
  defaults import $BUNDLE_ID "$DEST/$BUNDLE_ID.plist"
EOF
