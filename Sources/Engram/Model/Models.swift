import AppKit
import Foundation
import SwiftUI

// 모델 자체는 EngramCore 에 있다. 여기는 맥 화면(AppKit)에서만 쓰는 부분.

// NSColor(RGBA) 는 EngramLibrary 의 PlatformColor 확장에 있다

extension Mark {
    /// 페이지 위 형광펜 색 (반투명)
    var highlightColor: NSColor { NSColor(highlightRGBA) }

    /// 펜·가림막·UI 에 쓰는 진한 색
    var solidColor: NSColor { NSColor(solidRGBA) }
}

extension Card {
    var tint: NSColor { NSColor(tintRGBA) }
}

extension DocumentRecord {
    var importKind: ImportKind { source.flatMap { ImportKind(rawValue: $0.kind) } ?? .pdf }

    /// 화면에 보일 과목: 과목별 복습을 꺼 두면 nil
    var activeSubject: StudySubject? { StudySettings.shared.subjectStages ? subjectKind : nil }
}

extension Folder {
    /// 화면에 보일 폴더 과목: 과목별 복습을 꺼 두면 nil
    var activeSubject: StudySubject? {
        StudySettings.shared.subjectStages ? subject.flatMap(StudySubject.init(rawValue:)) : nil
    }
}

extension Theme {
    static let occlusion = NSColor(ThemeColors.occlusion)
}

// Scheduler.next, ReviewQueue.documentRank(store) 는 EngramLibrary 로 옮겼다 (iPad 도 같이 쓴다)

func roundedPath(_ r: CGRect, radius: CGFloat) -> CGPath {
    let rr = max(0, min(radius, r.width / 2 - 0.01, r.height / 2 - 0.01))
    return CGPath(roundedRect: r, cornerWidth: rr, cornerHeight: rr, transform: nil)
}
