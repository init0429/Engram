#!/bin/bash
# 성능 기준 (카드 2만 장, 복습 기록 10만 건): ./scripts/perf.sh
# 앱과 같은 최적화 빌드로 PerformanceTests 만 돌린다. 걸린 시간은 ⏱ 줄로 나온다.
set -euo pipefail
cd "$(dirname "$0")/.."
./test.sh -c release -Xswiftc -enable-testing --filter PerformanceTests "$@"
