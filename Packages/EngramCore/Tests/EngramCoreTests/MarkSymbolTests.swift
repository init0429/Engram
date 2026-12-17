import Testing
@testable import EngramCore

@Suite("형광펜 종류는 모양으로도 구별")
struct MarkSymbolTests {
    @Test("종류마다 기호가 다르다")
    func distinct() {
        let symbols = Mark.allCases.map(\.symbol)
        #expect(Set(symbols).count == Mark.allCases.count)
        #expect(symbols.allSatisfy { !$0.isEmpty })
    }
}
