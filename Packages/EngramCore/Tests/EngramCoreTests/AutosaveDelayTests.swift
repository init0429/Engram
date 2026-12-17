import Foundation
import Testing
@testable import EngramCore

@Suite("필기 자동 저장 간격")
struct AutosaveDelayTests {
    @Test("저장이 빠르면 원래 간격, 느리면 늘리되 1분을 넘지 않는다")
    func delay() {
        #expect(AutosaveDelay.next(base: 4, lastWrite: nil) == 4)
        #expect(AutosaveDelay.next(base: 4, lastWrite: 0.05) == 4)
        #expect(AutosaveDelay.next(base: 4, lastWrite: 1) == 15)
        #expect(AutosaveDelay.next(base: 3, lastWrite: 2) == 30)
        #expect(AutosaveDelay.next(base: 4, lastWrite: 10) == AutosaveDelay.maximum)
        #expect(AutosaveDelay.next(base: 4, lastWrite: .nan) == 4)
        #expect(AutosaveDelay.next(base: 4, lastWrite: -1) == 4)
    }
}
