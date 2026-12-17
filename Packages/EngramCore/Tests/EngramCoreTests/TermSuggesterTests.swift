import Foundation
import Testing
@testable import EngramCore

@Suite("카드 후보 찾기")
struct TermSuggesterTests {
    func terms(_ sentence: String, _ full: String = "") -> [String] {
        TermSuggester.definitions(in: sentence, fullText: full).map(\.0)
    }

    @Test("한국어 정의 문장")
    func koreanDefinitions() {
        #expect(terms("광합성이란 빛 에너지를 이용해 양분을 만드는 과정이다.") == ["광합성"])
        #expect(terms("함수란 한 값에 값 하나를 짝짓는 규칙이다.") == ["함수"])
        #expect(terms("세포 호흡은 포도당을 분해해 에너지를 얻는 과정을 말한다.") == ["세포 호흡"])
        #expect(terms("효소는 생체 반응을 빠르게 하는 단백질로 정의된다.") == ["효소"])
        #expect(terms("이처럼 빛을 이용해 양분을 만드는 과정을 광합성이라고 한다.", "광합성은 엽록체에서") == ["광합성"])
    }

    @Test("'이' 가 조사인지 낱말의 일부인지 문서에서 가린다")
    func copula() {
        // 받침 뒤의 '이' 는 기본적으로 조사
        #expect(TermSuggester.stripCopula("광합성이", fullText: "") == "광합성")
        #expect(TermSuggester.stripCopula("물질이", fullText: "물질은 원자로 되어 있다") == "물질")
        // 문서에 '고양이는' 만 있고 '고양은' 은 없으니 '고양이' 가 한 낱말
        #expect(TermSuggester.stripCopula("고양이", fullText: "고양이는 귀엽다") == "고양이")
        // 받침 없는 글자 뒤의 '이' 는 늘 낱말의 일부
        #expect(TermSuggester.stripCopula("나비이", fullText: "") == "나비이")
        // 두 글자 낱말(넓이·길이)은 건드리지 않는다
        #expect(TermSuggester.stripCopula("넓이", fullText: "") == "넓이")
    }

    @Test("조사로 끝나는 앞 낱말은 용어에서 뺀다")
    func particleWords() {
        #expect(TermSuggester.dropParticleWords("과정을 광합성이") == "광합성이")
        #expect(TermSuggester.dropParticleWords("세포 호흡") == "세포 호흡")
    }

    @Test("영어 정의 문장")
    func englishDefinitions() {
        #expect(terms("Osmosis is defined as the movement of water across a membrane.") == ["Osmosis"])
        #expect(terms("The mitochondrion refers to the organelle that produces ATP.") == ["mitochondrion"])
        #expect(terms("This process is called natural selection by biologists.") == ["natural selection"])
    }

    @Test("용어 풀이 괄호")
    func glosses() {
        let found = TermSuggester.definitions(in: "세포에는 미토콘드리아(mitochondria)가 있어 에너지를 만든다.")
        #expect(found.map(\.0) == ["미토콘드리아"])
        #expect(found.first?.1 == .gloss)
        #expect(terms("광합성(光合成)은 식물의 중요한 작용이다.").contains("광합성"))
    }

    @Test("대명사·긴 구절은 후보가 아니다")
    func rejectsNoise() {
        #expect(terms("이것은 우리가 앞에서 본 것을 말한다.").isEmpty)
        #expect(!TermSuggester.isPlausibleTerm("this"))
        #expect(!TermSuggester.isPlausibleTerm("a b c d e"))
        #expect(!TermSuggester.isPlausibleTerm("x"))
        #expect(!TermSuggester.isPlausibleTerm("12"))
    }

    @Test("문서 전체: 이미 만든 카드는 빼고, 같은 말은 하나만, 문서 순서대로")
    func suggestForDocument() {
        let pages = [
            TermSuggester.PageText(page: 0, text: "광합성이란 빛 에너지로 양분을 만드는 과정이다. 광합성은 엽록체에서 일어난다."),
            TermSuggester.PageText(page: 1, text: "세포 호흡은 양분을 분해해 에너지를 얻는 과정을 말한다. 광합성이란 다시 말해 양분 만들기이다.",
                                   emphasized: ["엽록체"]),
            TermSuggester.PageText(page: 2, text: "효소는 반응을 빠르게 하는 단백질로 정의된다. 엽록체는 식물 세포에 있다."),
        ]
        let all = TermSuggester.suggest(pages: pages)
        #expect(all.filter { $0.term == "광합성" }.count == 1)
        #expect(all.first(where: { $0.term == "광합성" })?.page == 0)
        #expect(all.contains { $0.term == "세포 호흡" && $0.kind == .definition && $0.mark == .definition })
        // 굵은 글씨가 들어 있는 문장을 찾지 못하면 후보로 만들지 않는다 (2쪽엔 '엽록체' 가 없다)
        #expect(!all.contains { $0.term == "엽록체" && $0.page == 1 })
        #expect(all.map(\.page) == all.map(\.page).sorted())

        let rest = TermSuggester.suggest(pages: pages, existingAnswers: ["광합성", "효소"])
        #expect(!rest.contains { $0.term == "광합성" || $0.term == "효소" })
    }

    @Test("굵은 글씨 후보는 그 문장을 빈칸 문맥으로")
    func emphasis() {
        let pages = [TermSuggester.PageText(page: 3, text: "물질이 녹는 현상을 용해라고 부른다. 소금물에서 소금은 용질이다.",
                                            emphasized: ["용질"])]
        let all = TermSuggester.suggest(pages: pages)
        let solute = all.first { $0.term == "용질" }
        #expect(solute?.kind == .emphasis)
        #expect(solute?.sentence == "소금물에서 소금은 용질이다.")
        #expect(solute?.front.contains("용질") == false)
        #expect(all.contains { $0.term == "용해" })
    }

    @Test("PDF 원문에서 후보 자리 찾기: 줄바꿈을 건너고, 같은 말이 여러 번이면 후보 문장 안의 것")
    func locate() {
        let raw = "1. 세포 호흡\n세포 호흡은 중요하다. 세포\n호흡은 포도당을 분해해 에너지를 얻는 과정을 말한다."
        let sentence = "세포 호흡은 포도당을 분해해 에너지를 얻는 과정을 말한다."
        let r = TermSuggester.locate(term: "세포 호흡", sentence: sentence, in: raw)
        #expect(r == NSRange(location: 22, length: 5))
        #expect(NSString(string: raw).substring(with: r!) == "세포\n호흡")
        #expect(TermSuggester.locate(term: "세포 호흡", sentence: "다른 문장이다.", in: raw) == nil)
        #expect(TermSuggester.locate(term: "세포 호흡", sentence: "다른 문장이다.", in: raw, anywhere: true)?.location == 3)
        // 낱말 가운데서 줄이 바뀐 곳
        let wrapped = "반응이 일어나는 곳을 엽록\n체라고 한다."
        let w = TermSuggester.locate(term: "엽록체", sentence: "반응이 일어나는 곳을 엽록체라고 한다.", in: wrapped)
        #expect(w.map { NSString(string: wrapped).substring(with: $0) } == "엽록\n체")
    }

    @Test("PDF 줄바꿈: 낱말 가운데서 끊긴 줄은 붙이고, 짧은 제목 줄은 문장과 나눈다")
    func pdfLines() {
        let raw = """
        1. 광합성
        광합성이란 식물이 빛 에너지를 이용해 이산화 탄소와 물로 포도당을 만드는 과정이다. 광합
        성은 엽록체에서 일어나며, 이때 산소가 나온다. 세포 안에서 이 반응이 일어나는 곳을 엽록
        체라고 한다. 엽록체에는 엽록소(chlorophyll)가 들어 있다. Osmosis is
        defined as the movement of water. 미토콘드리아
        는 세포 호흡이 일어나는 곳이다.
        """
        let pairs = TermSuggester.wordPairs([raw])
        let sentences = TermSuggester.sentences(fromPDFText: raw, pairs: pairs)
        #expect(sentences.first == "광합성이란 식물이 빛 에너지를 이용해 이산화 탄소와 물로 포도당을 만드는 과정이다.")
        #expect(sentences.contains("광합성은 엽록체에서 일어나며, 이때 산소가 나온다."))
        #expect(sentences.contains("세포 안에서 이 반응이 일어나는 곳을 엽록체라고 한다."))
        #expect(sentences.contains("Osmosis is defined as the movement of water."))
        #expect(sentences.contains("미토콘드리아는 세포 호흡이 일어나는 곳이다."))
        // 줄바꿈을 건너 생긴 글자 쌍은 붙임 근거가 되지 않는다 ("을엽" 은 어느 낱말 안에도 없다)
        #expect(!pairs.contains("을엽"))

        let found = TermSuggester.suggest(pages: [TermSuggester.PageText(page: 0, text: raw, emphasized: ["엽록\n체", "미토콘드리아"])])
        let terms = Set(found.map(\.term))
        #expect(terms.isSuperset(of: ["광합성", "엽록체", "엽록소", "Osmosis", "미토콘드리아"]))
        #expect(!terms.contains { $0.contains(" ") && $0.hasPrefix("광합성") })
        // 찾은 후보는 모두 원문에서 다시 찾을 수 있다
        for s in found {
            #expect(TermSuggester.locate(term: s.term, sentence: s.sentence, in: raw) != nil, "\(s.term)")
        }
    }

    @Test("후보 수 제한")
    func limit() {
        let text = (0..<60).map { "용어\($0)이란 설명 \($0)번 문장이다." }.joined(separator: " ")
        let all = TermSuggester.suggest(pages: [TermSuggester.PageText(page: 0, text: text)], limit: 10)
        #expect(all.count == 10)
    }
}
