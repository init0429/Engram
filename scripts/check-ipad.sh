#!/bin/bash
# iPad·iPhone 앱과 위젯 코드를 Xcode 없이 컴파일 검사한다 (맥 Catalyst 대상으로 타입 검사).
# UIKit·PencilKit·PDFKit·SwiftUI 를 쓰는 코드가 맞게 쓰였는지 본다. 실제 iPadOS 빌드는 GitHub Actions 에서 한다.
set -euo pipefail
cd "$(dirname "$0")/.."

SDK="$(xcrun --sdk macosx --show-sdk-path)"
TARGET="${ARCH:-$(uname -m)}-apple-ios17.0-macabi"
OUT=".build/ipad-check"
rm -rf "$OUT" && mkdir -p "$OUT"
FLAGS=(-target "$TARGET" -sdk "$SDK"
       -Fsystem "$SDK/System/iOSSupport/System/Library/Frameworks"
       -I "$SDK/System/iOSSupport/usr/lib/swift" -I "$OUT")

echo "▸ EngramCore (Catalyst)"
swiftc "${FLAGS[@]}" -swift-version 6 -parse-as-library -module-name EngramCore -emit-module \
  -emit-module-path "$OUT/EngramCore.swiftmodule" Packages/EngramCore/Sources/EngramCore/*.swift

echo "▸ EngramLibrary (Catalyst)"
swiftc "${FLAGS[@]}" -swift-version 5 -parse-as-library -module-name EngramLibrary -emit-module \
  -emit-module-path "$OUT/EngramLibrary.swiftmodule" Packages/EngramCore/Sources/EngramLibrary/*.swift

echo "▸ EngramViews (Catalyst)"
swiftc "${FLAGS[@]}" -swift-version 5 -parse-as-library -module-name EngramViews -emit-module \
  -emit-module-path "$OUT/EngramViews.swiftmodule" Packages/EngramCore/Sources/EngramViews/*.swift

echo "▸ iPad 앱 (Catalyst 타입 검사)"
find iPad/Engram -name '*.swift' -print0 | xargs -0 swiftc "${FLAGS[@]}" -swift-version 5 -parse-as-library \
  -module-name EngramPad -typecheck -warnings-as-errors

echo "▸ 위젯 (Catalyst 타입 검사)"
swiftc "${FLAGS[@]}" -swift-version 5 -parse-as-library -module-name EngramWidgets -typecheck -warnings-as-errors \
  iPad/Widgets/*.swift

echo "✓ iPad·iPhone 앱과 위젯 코드 컴파일 검사 통과"
