// swift-tools-version:6.0
import PackageDescription

// 맥 앱과 iPad 앱이 같이 쓰는 코드. 화면(AppKit·UIKit)은 넣지 않는다.
// - EngramCore: 모델, 복습 일정(FSRS), 카드 순서, 저장 형식, 카드 후보, 동기화 병합 규칙 (순수 로직, Swift 6)
// - EngramLibrary: 라이브러리 저장소(Store), 공부 설정, iCloud 동기화 (파일을 다루는 부분)
let package = Package(
    name: "EngramCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "EngramCore", targets: ["EngramCore", "EngramLibrary"]),
    ],
    targets: [
        .target(name: "EngramCore"),
        .target(
            name: "EngramLibrary",
            dependencies: ["EngramCore"],
            // 앱 코드가 메인 스레드에서 바로 부르는 ObservableObject 들이라 Swift 5 방식으로 둔다
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "EngramCoreTests", dependencies: ["EngramCore"]),
        .testTarget(
            name: "EngramLibraryTests",
            dependencies: ["EngramLibrary"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
