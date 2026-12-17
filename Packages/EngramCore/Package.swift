// swift-tools-version:6.0
import PackageDescription

// 맥 앱과 iPad·iPhone 앱이 같이 쓰는 코드. AppKit·UIKit 뷰는 넣지 않는다.
// - EngramCore: 모델, 복습 일정(FSRS), 카드 순서, 저장 형식, 카드 후보, 동기화 병합 규칙 (순수 로직, Swift 6)
// - EngramLibrary: 라이브러리 저장소(Store), 공부 설정, iCloud 동기화, PDF 위 카드 만들기 (파일·PDFKit)
// - EngramViews: 두 앱이 같이 쓰는 SwiftUI 화면 (프로필 설문, 문제 카드, 질문 만들기, 카드 후보 등)
// 위젯은 EngramCoreModel(EngramCore 만)을 쓴다. 위젯은 메모리가 작아 저장소·화면 코드를 싣지 않는다.
#if os(Linux)
// Linux(나중에 Android 앱이 같은 코어를 쓸지 미리 확인하는 CI)에서는 순수 로직인 EngramCore 만 빌드하고 테스트한다.
// EngramLibrary·EngramViews 는 PDFKit·SwiftUI 가 있어야 한다.
let package = Package(
    name: "EngramCore",
    products: [
        .library(name: "EngramCoreModel", targets: ["EngramCore"]),
    ],
    targets: [
        .target(name: "EngramCore"),
        .testTarget(name: "EngramCoreTests", dependencies: ["EngramCore"]),
    ]
)
#else
let package = Package(
    name: "EngramCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "EngramCore", targets: ["EngramCore", "EngramLibrary", "EngramViews"]),
        .library(name: "EngramCoreModel", targets: ["EngramCore"]),
    ],
    targets: [
        .target(name: "EngramCore"),
        .target(
            name: "EngramLibrary",
            dependencies: ["EngramCore"],
            // 앱 코드가 메인 스레드에서 바로 부르는 ObservableObject 들이라 Swift 5 방식으로 둔다
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "EngramViews",
            dependencies: ["EngramCore", "EngramLibrary"],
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
#endif
