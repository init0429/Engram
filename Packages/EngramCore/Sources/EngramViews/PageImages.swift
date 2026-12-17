import CoreGraphics
import Foundation
import SwiftUI

#if os(macOS)
import AppKit
public typealias PlatformImage = NSImage
#else
import UIKit
public typealias PlatformImage = UIImage
#endif

/// 문서 한 쪽의 영역 그림. 그리는 방법은 앱이 정한다 (맥은 PageImageCache, iPad 는 PDF 를 iCloud 에서 조정해 읽는다).
public enum PageImages {
    public static var region: (_ docID: UUID, _ page: Int, _ rect: CGRect) -> PlatformImage? = { _, _, _ in nil }

    public static func image(docID: UUID, page: Int, rect: CGRect) -> Image? {
        region(docID, page, rect).map(Image.init(platformImage:))
    }
}

extension Image {
    public init(platformImage: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: platformImage)
        #else
        self.init(uiImage: platformImage)
        #endif
    }
}

extension View {
    /// 고른 상태를 VoiceOver 에 알린다. `.accessibilityAddTraits(on ? .isSelected : [])` 처럼 쓰면
    /// 예전 Swift(CI) 가 화면 body 전체 타입 검사를 오래 끌어서 따로 둔다.
    public func accessibilitySelected(_ on: Bool) -> some View {
        let traits: AccessibilityTraits = on ? .isSelected : AccessibilityTraits()
        return accessibilityAddTraits(traits)
    }

    /// 맥은 링크 모양 버튼, iPad·iPhone 은 테두리 없는 버튼
    @ViewBuilder
    public func linkButtonStyle() -> some View {
        #if os(macOS)
        buttonStyle(.link)
        #else
        buttonStyle(.borderless)
        #endif
    }

    /// 맥은 테두리 있는 목록, iPad·iPhone 은 기본 목록
    @ViewBuilder
    public func borderedListStyle() -> some View {
        #if os(macOS)
        listStyle(.bordered)
        #else
        listStyle(.plain)
        #endif
    }

    /// 맥은 라디오 단추, iPad·iPhone 은 메뉴
    @ViewBuilder
    public func radioPickerStyle() -> some View {
        #if os(macOS)
        pickerStyle(.radioGroup)
        #else
        pickerStyle(.inline)
        #endif
    }

    /// 맥은 네모 체크 상자, iPad·iPhone 은 스위치
    @ViewBuilder
    public func checkboxStyle() -> some View {
        #if os(macOS)
        toggleStyle(.checkbox)
        #else
        toggleStyle(.switch)
        #endif
    }
}

extension Color {
    /// 글 바탕색 (맥 textBackground, iPad systemBackground)
    public static var paperBackground: Color {
        #if os(macOS)
        Color(nsColor: .textBackgroundColor)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }
}
