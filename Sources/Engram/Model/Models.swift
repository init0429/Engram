import AppKit
import Foundation
import SwiftUI

// 모델 자체는 EngramCore 에 있다. 여기는 맥 화면(AppKit)에서만 쓰는 부분.

extension NSColor {
    convenience init(_ c: RGBA) {
        self.init(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
    }
}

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

extension Scheduler {
    /// 설정의 목표 기억률로 카드의 다음 일정을 잡는다 (FSRS-6)
    static func next(_ card: Card, _ rating: Rating, now: Date = Date()) -> SRSState {
        schedule(card, rating, now: now, retention: StudySettings.shared.retention)
    }
}

extension ReviewQueue {
    /// 사이드바에 보이는 순서: 폴더 순서 → 폴더 안 문서 → 폴더 밖 문서
    static func documentRank(_ store: Store) -> [UUID: Int] {
        documentRank(folders: store.folders, documents: store.documents)
    }
}

func roundedPath(_ r: CGRect, radius: CGFloat) -> CGPath {
    let rr = max(0, min(radius, r.width / 2 - 0.01, r.height / 2 - 0.01))
    return CGPath(roundedRect: r, cornerWidth: rr, cornerHeight: rr, transform: nil)
}
