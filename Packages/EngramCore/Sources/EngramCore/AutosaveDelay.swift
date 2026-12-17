import Foundation

/// 필기한 PDF 를 저장하기 전에 기다리는 시간 (v1.0 성능 기준).
/// PDFKit 은 저장할 때마다 문서 전체를 다시 쓴다. 1,000쪽에 칠한 곳 2,000개면 1~4초 걸리고 그동안 화면이 멈춘다.
/// 그래서 지난번 저장에 오래 걸렸으면 그만큼 덜 자주 저장한다. 문서를 닫거나 앱을 내릴 때는 늘 바로 저장한다.
public enum AutosaveDelay {
    /// 가장 길게 기다리는 시간 (그 사이에 앱이 꺼지면 이만큼의 필기를 잃을 수 있다)
    public static let maximum: TimeInterval = 60

    /// 저장에 걸린 시간의 15배를 기다린다: 멈춰 있는 시간이 쓰는 시간의 7% 안팎이 되게.
    /// base 보다 짧지 않고 maximum 보다 길지 않다.
    public static func next(base: TimeInterval, lastWrite: TimeInterval?) -> TimeInterval {
        guard let lastWrite, lastWrite.isFinite, lastWrite > 0 else { return base }
        return min(maximum, max(base, lastWrite * 15))
    }
}
