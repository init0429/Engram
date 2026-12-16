// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Engram",
    platforms: [.macOS(.v14)],
    dependencies: [
        // 맥 앱과 iPad 앱이 같이 쓰는 코어 (모델, FSRS, 카드 순서, 저장 형식)
        .package(path: "Packages/EngramCore"),
    ],
    targets: [
        .executableTarget(
            name: "Engram",
            dependencies: [.product(name: "EngramCore", package: "EngramCore")],
            path: "Sources/Engram"
        ),
    ]
)
