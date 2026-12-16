import AppKit
import SwiftUI

enum PenWidth: Int, CaseIterable, Identifiable {
    case fine, medium, bold

    var id: Int { rawValue }

    /// 페이지 좌표(pt) 기준 선 굵기 — 확대해도 종이 위 굵기는 그대로
    var points: CGFloat {
        switch self {
        case .fine: return 0.9
        case .medium: return 1.6
        case .bold: return 2.8
        }
    }

    /// 툴바에 그릴 점 크기
    var dot: CGFloat {
        switch self {
        case .fine: return 4
        case .medium: return 6.5
        case .bold: return 9.5
        }
    }

    var label: String {
        switch self {
        case .fine: return "얇게"
        case .medium: return "보통"
        case .bold: return "굵게"
        }
    }
}

/// 형광펜(의미 색)과 분리된 일반 필기용 펜 설정. 모든 문서에서 공유되고 앱을 다시 켜도 유지된다.
final class PenSettings: ObservableObject {
    static let shared = PenSettings()

    static let palette: [(name: String, color: NSColor)] = [
        ("검정", NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 1)),
        ("파랑", NSColor(srgbRed: 0.12, green: 0.37, blue: 0.84, alpha: 1)),
        ("빨강", NSColor(srgbRed: 0.85, green: 0.19, blue: 0.19, alpha: 1)),
        ("초록", NSColor(srgbRed: 0.12, green: 0.58, blue: 0.31, alpha: 1)),
        ("주황", NSColor(srgbRed: 0.88, green: 0.48, blue: 0.00, alpha: 1)),
        ("보라", NSColor(srgbRed: 0.48, green: 0.25, blue: 0.82, alpha: 1)),
    ]

    private let defaults = UserDefaults.standard

    /// 0...5 = 팔레트, -1 = 사용자 지정 색
    @Published var colorIndex: Int { didSet { defaults.set(colorIndex, forKey: "pen.color") } }
    @Published var customColor: Color { didSet { saveCustom() } }
    @Published var width: PenWidth { didSet { defaults.set(width.rawValue, forKey: "pen.width") } }
    @Published var marker: Bool { didSet { defaults.set(marker, forKey: "pen.marker") } }
    /// 태블릿 펜으로 그으면 선택 도구에서도 바로 필기
    @Published var stylusAutoPen: Bool { didSet { defaults.set(stylusAutoPen, forKey: "pen.stylusAuto") } }

    init() {
        let d = UserDefaults.standard
        _colorIndex = Published(initialValue: d.object(forKey: "pen.color") as? Int ?? 0)
        _width = Published(initialValue: (d.object(forKey: "pen.width") as? Int).flatMap(PenWidth.init(rawValue:)) ?? .medium)
        _marker = Published(initialValue: d.bool(forKey: "pen.marker"))
        _stylusAutoPen = Published(initialValue: d.object(forKey: "pen.stylusAuto") as? Bool ?? true)
        if let c = d.array(forKey: "pen.custom") as? [Double], c.count == 3 {
            _customColor = Published(initialValue: Color(.sRGB, red: c[0], green: c[1], blue: c[2], opacity: 1))
        } else {
            _customColor = Published(initialValue: Color(.sRGB, red: 0.0, green: 0.55, blue: 0.6, opacity: 1))
        }
    }

    private func saveCustom() {
        guard let c = NSColor(customColor).usingColorSpace(.sRGB) else { return }
        defaults.set([Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)], forKey: "pen.custom")
    }

    var baseColor: NSColor {
        if colorIndex >= 0, colorIndex < Self.palette.count { return Self.palette[colorIndex].color }
        return NSColor(customColor).usingColorSpace(.sRGB) ?? .black
    }

    var colorName: String {
        if colorIndex >= 0, colorIndex < Self.palette.count { return Self.palette[colorIndex].name }
        return "사용자 색"
    }

    var strokeColor: NSColor { marker ? baseColor.withAlphaComponent(0.33) : baseColor }
    var strokeWidth: CGFloat { marker ? max(width.points * 5, 7) : width.points }

    func step(width delta: Int) {
        let next = min(max(width.rawValue + delta, 0), PenWidth.allCases.count - 1)
        width = PenWidth(rawValue: next) ?? width
    }
}
