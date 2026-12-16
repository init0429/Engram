#if canImport(SwiftUI)
import SwiftUI

// 맥과 iPad 가 같은 색을 쓰도록 SwiftUI 색은 여기 한곳에 둔다.

public extension RGBA {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

public extension Mark {
    var color: Color { solidRGBA.color }
}

public extension Rating {
    var color: Color {
        switch self {
        case .again: return .red
        case .hard: return .orange
        case .good: return .green
        case .easy: return .blue
        }
    }

    var key: KeyEquivalent { KeyEquivalent(Character(String(rawValue))) }
}

public extension StudySubject {
    var color: Color {
        switch self {
        case .math: return .blue
        case .science: return .teal
        case .korean: return .orange
        case .language: return .purple
        case .social: return .brown
        case .computing: return .indigo
        case .medicine: return .red
        }
    }
}

public extension Folder {
    static let palette: [Color] = [.blue, .purple, .pink, .red, .orange, .yellow, .green, .teal, .gray]

    var color: Color { Folder.palette[paletteIndex] }
}

public enum Theme {
    public static var occlusionColor: Color { ThemeColors.occlusion.color }
}
#endif
