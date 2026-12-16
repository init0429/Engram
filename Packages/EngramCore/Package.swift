// swift-tools-version:6.0
import PackageDescription

// 맥 앱과 iPad 앱이 같이 쓰는 코어: 모델, 복습 일정(FSRS), 카드 순서, 저장 형식.
// 화면(AppKit·UIKit)은 넣지 않는다. 그래야 두 앱이 같은 규칙으로 카드를 다룬다.
let package = Package(
    name: "EngramCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "EngramCore", targets: ["EngramCore"]),
    ],
    targets: [
        .target(name: "EngramCore"),
        .testTarget(name: "EngramCoreTests", dependencies: ["EngramCore"]),
    ]
)
