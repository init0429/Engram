#!/bin/bash
# 코어 단위 테스트: ./test.sh
# Xcode 없이 Command Line Tools 만 있으면 Swift Testing 프레임워크 경로를 직접 알려 줘야 한다.
set -euo pipefail
cd "$(dirname "$0")"

EXTRA=()
DEV="$(xcode-select -p 2>/dev/null || true)"
if [[ "$DEV" == *CommandLineTools* ]]; then
  F="$DEV/Library/Developer/Frameworks"
  L="$DEV/Library/Developer/usr/lib"
  EXTRA=(-Xswiftc "-F$F" -Xlinker "-F$F" -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$L")
fi

echo "▸ swift test (EngramCore)"
swift test --package-path Packages/EngramCore ${EXTRA[@]+"${EXTRA[@]}"} "$@"
