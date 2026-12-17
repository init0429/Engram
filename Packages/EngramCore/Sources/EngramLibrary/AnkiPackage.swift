import CoreGraphics
import CoreText
import CryptoKit
import EngramCore
import Foundation

/// Anki 덱 파일(.apkg) 가져오기와 내보내기 (v1.0).
/// - 가져오기: 덱마다 카드 목록을 담은 PDF 문서를 하나 만들고, 그 문서의 카드로 넣는다. 글자만 옮긴다(그림·소리는 뺀다).
///   Anki 2.1.50 부터 기본인 새 형식(collection.anki21b, zstd 압축)은 읽지 못해서, 내보낼 때 '이전 버전 지원'을 켜 달라고 안내한다.
/// - 내보내기: 예전 형식(collection.anki2, 스키마 11)으로 쓴다. 지금 Anki 도 읽는다.
///   질문 카드 → 기본 노트, 빈칸 카드 → Cloze 노트, 그림 카드(가리개·문제) → 그림을 넣은 기본 노트(그림을 줄 때만).
public enum AnkiPackage {
    public enum Failure: LocalizedError, Equatable {
        case notAnki
        case newFormatOnly
        case noCards
        case alreadyImported(String)

        public var errorDescription: String? {
            switch self {
            case .notAnki: return "Anki 덱 파일(.apkg)이 아니에요."
            case .newFormatOnly:
                return "새 Anki 형식이라 아직 읽지 못해요. Anki에서 덱을 내보낼 때 '이전 Anki 버전 지원(Support older Anki versions)'을 켜고 다시 내보내 주세요."
            case .noCards: return "옮길 수 있는 글자 카드가 없어요."
            case .alreadyImported(let title): return "이미 가져온 파일이에요 (\(title))."
            }
        }
    }

    // MARK: 읽기

    public struct ParsedCard: Equatable {
        public var kind: CardKind
        public var prompt: String
        public var answer: String
        public var note: String?
        public var schedule: AnkiConvert.AnkiSchedule
    }

    public struct ParsedNote: Equatable {
        /// 문서에 적을 첫 줄과 덧붙일 말
        public var title: String
        public var detail: String
        public var cards: [ParsedCard]
    }

    public struct ParsedDeck: Equatable {
        public var name: String
        public var notes: [ParsedNote]
        public var cardCount: Int { notes.reduce(0) { $0 + $1.cards.count } }
    }

    public struct Parsed: Equatable {
        public var decks: [ParsedDeck]
        /// 모음을 만든 날 (복습 카드 날짜의 기준)
        public var created: Date
        /// 글자가 없어 건너뛴 카드
        public var skipped: Int
        /// 그림·소리를 뺀 카드
        public var withMedia: Int
    }

    public static func parse(_ url: URL) throws -> Parsed {
        let zip: ZipArchive.Reader
        do { zip = try ZipArchive.Reader(url: url) } catch { throw Failure.notAnki }
        let names = Set(zip.entries.map(\.name))
        let entry: String
        if names.contains("collection.anki21") {
            entry = "collection.anki21"
        } else if names.contains("collection.anki21b") {
            throw Failure.newFormatOnly
        } else if names.contains("collection.anki2") {
            entry = "collection.anki2"
        } else {
            throw Failure.notAnki
        }
        guard let bytes = try zip.data(entry) else { throw Failure.notAnki }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("anki-\(UUID().uuidString).db")
        try bytes.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let db = try SQLiteDB(path: tmp.path, readOnly: true)
        return try parse(db)
    }

    struct Model {
        var type: Int
        var fields: [String]
        /// ord → (앞면, 뒷면 서식)
        var templates: [Int: (q: String, a: String)]
    }

    static func parse(_ db: SQLiteDB) throws -> Parsed {
        let tables = try db.tableNames()
        guard tables.contains("col"), tables.contains("notes"), tables.contains("cards") else { throw Failure.notAnki }
        guard let col = try db.query("SELECT crt, models, decks FROM col").first else { throw Failure.notAnki }
        let created = Date(timeIntervalSince1970: TimeInterval(col["crt"]?.int ?? 0))
        let modelJSON = json(col["models"]?.text)
        // 새 스키마는 노트 종류를 따로 된 표에 둔다 (예전 형식 내보내기가 아니다)
        if modelJSON.isEmpty, tables.contains("notetypes") { throw Failure.newFormatOnly }
        var models: [Int64: Model] = [:]
        for (key, value) in modelJSON {
            guard let m = value as? [String: Any] else { continue }
            let id = Int64(key) ?? int64(m["id"]) ?? 0
            let fields = ((m["flds"] as? [[String: Any]]) ?? [])
                .sorted { (int64($0["ord"]) ?? 0) < (int64($1["ord"]) ?? 0) }
                .compactMap { $0["name"] as? String }
            var templates: [Int: (q: String, a: String)] = [:]
            for t in (m["tmpls"] as? [[String: Any]]) ?? [] {
                templates[Int(int64(t["ord"]) ?? 0)] = (t["qfmt"] as? String ?? "", t["afmt"] as? String ?? "")
            }
            models[id] = Model(type: Int(int64(m["type"]) ?? 0), fields: fields, templates: templates)
        }
        var deckNames: [Int64: String] = [:]
        for (key, value) in json(col["decks"]?.text) {
            guard let d = value as? [String: Any] else { continue }
            deckNames[Int64(key) ?? int64(d["id"]) ?? 0] = (d["name"] as? String) ?? "덱"
        }

        var notes: [Int64: (mid: Int64, fields: [String])] = [:]
        for row in try db.query("SELECT id, mid, flds FROM notes") {
            guard let id = row["id"]?.int, let mid = row["mid"]?.int else { continue }
            notes[id] = (mid, (row["flds"]?.text ?? "").components(separatedBy: "\u{1F}"))
        }

        var decks: [ParsedDeck] = []
        var deckIndex: [String: Int] = [:]
        var noteIndex: [Int64: (deck: Int, note: Int)] = [:]
        var skipped = 0, withMedia = 0
        let rows = try db.query("SELECT id, nid, did, ord, type, queue, due, ivl, factor, reps, lapses FROM cards ORDER BY did, nid, ord")
        for row in rows {
            guard let nid = row["nid"]?.int, let note = notes[nid], let model = models[note.mid] else { skipped += 1; continue }
            let ord = Int(row["ord"]?.int ?? 0)
            var values: [String: String] = [:]
            for (i, name) in model.fields.enumerated() where i < note.fields.count { values[name] = note.fields[i] }
            let schedule = AnkiConvert.AnkiSchedule(
                type: Int(row["type"]?.int ?? 0), queue: Int(row["queue"]?.int ?? 0), due: Int(row["due"]?.int ?? 0),
                interval: Int(row["ivl"]?.int ?? 0), factor: Int(row["factor"]?.int ?? 0),
                reps: Int(row["reps"]?.int ?? 0), lapses: Int(row["lapses"]?.int ?? 0))

            var card: ParsedCard?
            var title = "", detail = ""
            if model.type == 1 {
                let textField = clozeField(model) ?? model.fields.first ?? ""
                let html = values[textField] ?? ""
                if let c = AnkiConvert.convertCloze(html, number: ord + 1) {
                    let extra = model.fields.filter { $0 != textField }
                        .map { AnkiConvert.plainText(values[$0] ?? "") }.filter { !$0.isEmpty }.joined(separator: "\n")
                    card = ParsedCard(kind: c.kind, prompt: c.prompt, answer: c.answer, note: extra.isEmpty ? nil : extra,
                                      schedule: schedule)
                    title = AnkiConvert.clozeText(AnkiConvert.plainText(html), hiding: nil)
                    detail = extra
                }
            } else {
                let template = model.templates[ord] ?? model.templates.values.first ?? ("", "")
                let front = AnkiConvert.plainText(AnkiConvert.render(template.q, fields: values))
                let back = AnkiConvert.plainText(AnkiConvert.render(template.a, fields: values))
                if !front.isEmpty {
                    card = ParsedCard(kind: .question, prompt: front, answer: back, note: nil, schedule: schedule)
                    title = front
                    detail = back
                }
            }
            if values.values.contains(where: AnkiConvert.hasMedia) { withMedia += 1 }
            guard let card else { skipped += 1; continue }

            let deckName = deckNames[row["did"]?.int ?? 0] ?? "덱"
            let d: Int
            if let existing = deckIndex[deckName] {
                d = existing
            } else {
                d = decks.count
                deckIndex[deckName] = d
                decks.append(ParsedDeck(name: deckName, notes: []))
            }
            if let at = noteIndex[nid], at.deck == d {
                decks[d].notes[at.note].cards.append(card)
            } else {
                noteIndex[nid] = (d, decks[d].notes.count)
                decks[d].notes.append(ParsedNote(title: title, detail: detail, cards: [card]))
            }
        }
        return Parsed(decks: decks, created: created, skipped: skipped, withMedia: withMedia)
    }

    /// Cloze 노트 종류에서 빈칸이 든 필드 ({{cloze:Text}})
    static func clozeField(_ model: Model) -> String? {
        for (_, t) in model.templates.sorted(by: { $0.key < $1.key }) {
            if let r = t.q.range(of: #"\{\{cloze:([^}]+)\}\}"#, options: .regularExpression) {
                let tag = t.q[r].dropFirst("{{cloze:".count).dropLast(2)
                return String(tag).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    static func json(_ text: String?) -> [String: Any] {
        guard let text, let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return obj
    }

    static func int64(_ any: Any?) -> Int64? {
        switch any {
        case let v as Int64: return v
        case let v as Int: return Int64(v)
        case let v as NSNumber: return v.int64Value
        case let v as String: return Int64(v)
        default: return nil
        }
    }

    // MARK: 가져오기

    public struct ImportReport: Equatable, Sendable {
        public var documents: [UUID]
        public var cards: Int
        /// Anki 일정을 이어 간 카드
        public var scheduled: Int
        public var suspended: Int
        public var skipped: Int
        public var withMedia: Int
    }

    /// 가져올 준비를 마친 덱: PDF 는 이미 썼고, 라이브러리에 넣기만 하면 된다
    public struct Prepared: Sendable {
        public struct Document: Sendable {
            public var id: UUID
            public var title: String
            public var pdfURL: URL
            public var pageCount: Int
        }

        public var sourcePath: String
        public var documents: [Document]
        public var cards: [Card]
        public var report: ImportReport
    }

    /// keepSchedule: Anki 에서 복습하던 카드의 일정을 이어 간다 (아니면 모두 새 카드)
    @discardableResult
    public static func importPackage(_ url: URL, into store: Store, keepSchedule: Bool = true,
                                     now: Date = Date()) throws -> ImportReport {
        try checkNotImported(url, in: store)
        let prepared = try prepare(url, folder: documentsFolder(store), keepSchedule: keepSchedule, now: now)
        return commit(prepared, into: store, now: now)
    }

    /// 이미 가져온 파일이면 alreadyImported (메인 스레드에서)
    public static func checkNotImported(_ url: URL, in store: Store) throws {
        if let existing = store.document(forSourcePaths: [url.standardizedFileURL.path]) {
            throw Failure.alreadyImported(existing.title)
        }
    }

    /// 덱 PDF 를 둘 곳
    public static func documentsFolder(_ store: Store) -> URL {
        store.directory.appendingPathComponent("Documents", isDirectory: true)
    }

    /// 덱을 읽고 PDF 를 쓰고 카드를 만든다. 라이브러리는 건드리지 않아서 뒤에서 불러도 된다
    /// (카드가 수만 장이면 몇 초 걸린다).
    public static func prepare(_ url: URL, folder: URL, keepSchedule: Bool, now: Date = Date()) throws -> Prepared {
        let parsed = try parse(url)
        guard parsed.decks.contains(where: { $0.cardCount > 0 }) else { throw Failure.noCards }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var report = ImportReport(documents: [], cards: 0, scheduled: 0, suspended: 0, skipped: parsed.skipped,
                                  withMedia: parsed.withMedia)
        var documents: [Prepared.Document] = []
        var newCards: [Card] = []
        for deck in parsed.decks where deck.cardCount > 0 {
            let title = "Anki · " + deck.name.replacingOccurrences(of: "::", with: " › ")
            guard let pdf = DeckPDF.make(title: title, entries: deck.notes.map { ($0.title, $0.detail) }) else { continue }
            let docID = UUID()
            let pdfURL = folder.appendingPathComponent("Anki-\(docID.uuidString).pdf")
            try pdf.data.write(to: pdfURL, options: .atomic)
            documents.append(Prepared.Document(id: docID, title: title, pdfURL: pdfURL, pageCount: pdf.pageCount))
            report.documents.append(docID)
            for (i, note) in deck.notes.enumerated() {
                for parsedCard in note.cards {
                    var card = Card(id: UUID(), docID: docID, page: pdf.pages[i], kind: parsedCard.kind,
                                    mark: parsedCard.kind == .cloze ? .key : nil,
                                    prompt: parsedCard.prompt, answer: parsedCard.answer, createdAt: now,
                                    note: parsedCard.note)
                    if keepSchedule {
                        card.srs = AnkiConvert.srs(parsedCard.schedule, created: parsed.created, now: now)
                        if card.srs.phase != .new { report.scheduled += 1 }
                    } else {
                        card.srs = SRSState(phase: .new, due: now)
                    }
                    if parsedCard.schedule.suspended {
                        card.suspended = true
                        report.suspended += 1
                    }
                    newCards.append(card)
                }
            }
        }
        report.cards = newCards.count
        return Prepared(sourcePath: url.standardizedFileURL.path, documents: documents, cards: newCards, report: report)
    }

    /// 준비한 덱을 라이브러리에 넣는다 (메인 스레드에서)
    @discardableResult
    public static func commit(_ prepared: Prepared, into store: Store, now: Date = Date()) -> ImportReport {
        for doc in prepared.documents {
            store.addImported(id: doc.id, title: doc.title, pdfURL: doc.pdfURL, pageCount: doc.pageCount,
                              source: SourceInfo(kind: "apkg", files: [SourceFile(path: prepared.sourcePath)],
                                                 importedAt: now))
        }
        store.addCards(prepared.cards)
        return prepared.report
    }

    // MARK: 내보내기

    public struct ExportReport: Equatable, Sendable {
        public var notes: Int
        public var images: Int
        /// 옮기지 못한 카드 (그림 카드인데 그림을 주지 않았을 때 등)
        public var skipped: Int
    }

    /// 그림 카드의 앞·뒤 그림 (PNG). 앱이 쪽 그림을 그려 준다.
    public typealias ImageProvider = (Card) -> (front: Data, back: Data)?

    static let basicModelID: Int64 = 1_734_400_000_001
    static let clozeModelID: Int64 = 1_734_400_000_002

    @discardableResult
    public static func export(_ cards: [Card], title: (UUID) -> String, images: ImageProvider? = nil,
                              to url: URL, now: Date = Date()) throws -> ExportReport {
        let created = Calendar.current.startOfDay(for: now)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("anki-out-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let dbURL = tmp.appendingPathComponent("collection.anki2")
        let db = try SQLiteDB(path: dbURL.path, readOnly: false)
        try db.exec(schema)

        // 문서마다 덱 하나 ("Engram::문서 제목")
        var deckIDs: [UUID: Int64] = [:]
        var deckJSON: [String: Any] = ["1": deck(id: 1, name: "Default", now: now)]
        var nextDeck = Int64(now.timeIntervalSince1970 * 1000)
        for docID in cards.map(\.docID) where deckIDs[docID] == nil {
            nextDeck += 1
            deckIDs[docID] = nextDeck
            let name = "Engram::" + title(docID).replacingOccurrences(of: "::", with: ":")
            deckJSON[String(nextDeck)] = deck(id: nextDeck, name: name, now: now)
        }

        var media: [String: String] = [:]
        var mediaFiles: [(String, Data)] = []
        var report = ExportReport(notes: 0, images: 0, skipped: 0)
        var nextID = Int64(now.timeIntervalSince1970 * 1000)
        let mod = Int64(now.timeIntervalSince1970)
        try db.exec("BEGIN")
        for (position, card) in cards.enumerated() {
            var mid = basicModelID
            var fields: [String]
            switch card.kind {
            case .question where card.problem == nil:
                fields = [AnkiConvert.html(card.prompt), AnkiConvert.html(card.answer)]
            case .cloze where card.hasTextCloze && !card.answer.contains("}}") && !card.answer.contains("::"):
                let r = card.prompt.range(of: card.answer)!
                let text = AnkiConvert.html(String(card.prompt[..<r.lowerBound])) + "{{c1::" + AnkiConvert.html(card.answer)
                    + "}}" + AnkiConvert.html(String(card.prompt[r.upperBound...]))
                fields = [text, AnkiConvert.html(card.note ?? "")]
                mid = clozeModelID
            default:
                guard let pictures = images?(card) else { report.skipped += 1; continue }
                let front = "engram-\(card.id.uuidString)-q.png", back = "engram-\(card.id.uuidString)-a.png"
                for (name, data) in [(front, pictures.front), (back, pictures.back)] {
                    media[String(mediaFiles.count)] = name
                    mediaFiles.append((String(mediaFiles.count), data))
                }
                var question = "<img src=\"\(front)\">"
                if !card.prompt.isEmpty, card.kind == .question { question = AnkiConvert.html(card.prompt) + "<br>" + question }
                var answer = "<img src=\"\(back)\">"
                if let spec = card.problem { answer = "정답: " + AnkiConvert.html(spec.answerText) + "<br>" + answer }
                fields = [question, answer]
                report.images += 2
            }
            if card.kind == .question, card.problem == nil, let note = card.note, !note.isEmpty {
                fields[1] += "<br><br>" + AnkiConvert.html(note)
            }
            nextID += 1
            let nid = nextID
            let sort = AnkiConvert.plainText(fields[0])
            try db.run("INSERT INTO notes VALUES(?,?,?,?,?,?,?,?,?,?,?)", [
                .int(nid), .text(card.id.uuidString), .int(mid), .int(mod), .int(-1), .text(" Engram "),
                .text(fields.joined(separator: "\u{1F}")), .text(sort), .int(checksum(sort)), .int(0), .text(""),
            ])
            let s = AnkiConvert.schedule(card.srs, suspended: card.isSuspended, position: position, created: created)
            nextID += 1
            try db.run("INSERT INTO cards VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", [
                .int(nextID), .int(nid), .int(deckIDs[card.docID] ?? 1), .int(0), .int(mod), .int(-1),
                .int(Int64(s.type)), .int(Int64(s.queue)), .int(Int64(s.due)), .int(Int64(s.interval)),
                .int(Int64(s.factor)), .int(Int64(s.reps)), .int(Int64(s.lapses)), .int(0), .int(0), .int(0), .int(0),
                .text(""),
            ])
            report.notes += 1
        }
        let firstDeck = deckIDs.values.min() ?? 1
        let models: [String: Any] = [
            String(basicModelID): basicModel(deck: firstDeck, mod: mod),
            String(clozeModelID): clozeModel(deck: firstDeck, mod: mod),
        ]
        try db.run("INSERT INTO col VALUES(1,?,?,?,11,0,0,0,?,?,?,?,?)", [
            .int(Int64(created.timeIntervalSince1970)), .int(Int64(now.timeIntervalSince1970 * 1000)),
            .int(Int64(now.timeIntervalSince1970 * 1000)), .text(jsonText(colConf)), .text(jsonText(models)),
            .text(jsonText(deckJSON)), .text(jsonText(["1": deckConf])), .text("{}"),
        ])
        try db.exec("COMMIT")
        guard report.notes > 0 else { throw Failure.noCards }

        let zip = try ZipArchive.Writer(url: url, date: now)
        try zip.add("collection.anki2", data: try Data(contentsOf: dbURL))
        try zip.add("media", data: Data(jsonText(media).utf8))
        for (name, data) in mediaFiles { try zip.add(name, data: data, compress: false) }
        try zip.finish()
        return report
    }

    /// Anki 의 노트 검사값: 첫 필드 글자의 SHA-1 앞 8자리(16진)
    static func checksum(_ text: String) -> Int64 {
        let digest = Insecure.SHA1.hash(data: Data(text.utf8))
        let hex = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        return Int64(hex, radix: 16) ?? 0
    }

    static func jsonText(_ obj: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    static let schema = """
    CREATE TABLE col (id integer primary key, crt integer not null, mod integer not null, scm integer not null,
      ver integer not null, dty integer not null, usn integer not null, ls integer not null, conf text not null,
      models text not null, decks text not null, dconf text not null, tags text not null);
    CREATE TABLE notes (id integer primary key, guid text not null, mid integer not null, mod integer not null,
      usn integer not null, tags text not null, flds text not null, sfld integer not null, csum integer not null,
      flags integer not null, data text not null);
    CREATE TABLE cards (id integer primary key, nid integer not null, did integer not null, ord integer not null,
      mod integer not null, usn integer not null, type integer not null, queue integer not null, due integer not null,
      ivl integer not null, factor integer not null, reps integer not null, lapses integer not null, left integer not null,
      odue integer not null, odid integer not null, flags integer not null, data text not null);
    CREATE TABLE revlog (id integer primary key, cid integer not null, usn integer not null, ease integer not null,
      ivl integer not null, lastIvl integer not null, factor integer not null, time integer not null, type integer not null);
    CREATE TABLE graves (usn integer not null, oid integer not null, type integer not null);
    CREATE INDEX ix_notes_usn on notes (usn);
    CREATE INDEX ix_cards_usn on cards (usn);
    CREATE INDEX ix_revlog_usn on revlog (usn);
    CREATE INDEX ix_cards_nid on cards (nid);
    CREATE INDEX ix_cards_sched on cards (did, queue, due);
    CREATE INDEX ix_revlog_cid on revlog (cid);
    CREATE INDEX ix_notes_csum on notes (csum);
    """

    static let colConf: [String: Any] = [
        "activeDecks": [1], "curDeck": 1, "newSpread": 0, "collapseTime": 1200, "timeLim": 0, "estTimes": true,
        "dueCounts": true, "nextPos": 1, "sortType": "noteFld", "sortBackwards": false, "addToCur": true,
    ]

    static let deckConf: [String: Any] = [
        "id": 1, "name": "Default", "mod": 0, "usn": 0, "maxTaken": 60, "autoplay": true, "timer": 0, "replayq": true,
        "dyn": false,
        "new": ["delays": [1, 10], "ints": [1, 4, 7], "initialFactor": 2500, "order": 1, "perDay": 20, "bury": true,
                "separate": true],
        "rev": ["perDay": 200, "ease4": 1.3, "fuzz": 0.05, "ivlFct": 1, "maxIvl": 36500, "bury": true, "minSpace": 1],
        "lapse": ["delays": [10], "mult": 0, "minInt": 1, "leechFails": 8, "leechAction": 0],
    ]

    static func deck(id: Int64, name: String, now: Date) -> [String: Any] {
        ["id": id, "name": name, "desc": "", "mod": Int64(now.timeIntervalSince1970), "usn": -1, "collapsed": false,
         "browserCollapsed": false, "newToday": [0, 0], "revToday": [0, 0], "lrnToday": [0, 0], "timeToday": [0, 0],
         "dyn": 0, "conf": 1, "extendNew": 10, "extendRev": 50]
    }

    static func field(_ name: String, _ ord: Int) -> [String: Any] {
        ["name": name, "ord": ord, "sticky": false, "rtl": false, "font": "Arial", "size": 20, "media": []]
    }

    static let css = ".card { font-family: -apple-system, 'Apple SD Gothic Neo', sans-serif; font-size: 20px; text-align: center; color: black; background-color: white; }\n.cloze { font-weight: bold; color: #0a58ca; }\nimg { max-width: 100%; }"
    static let latexPre = "\\documentclass[12pt]{article}\n\\special{papersize=3in,5in}\n\\usepackage[utf8]{inputenc}\n\\usepackage{amssymb,amsmath}\n\\pagestyle{empty}\n\\setlength{\\parindent}{0in}\n\\begin{document}\n"

    static func basicModel(deck: Int64, mod: Int64) -> [String: Any] {
        ["id": basicModelID, "name": "Engram 기본", "type": 0, "mod": mod, "usn": -1, "sortf": 0, "did": deck,
         "tmpls": [["name": "Card 1", "ord": 0, "qfmt": "{{Front}}", "afmt": "{{FrontSide}}<hr id=answer>{{Back}}",
                    "did": NSNull(), "bqfmt": "", "bafmt": ""]],
         "flds": [field("Front", 0), field("Back", 1)], "css": css, "latexPre": latexPre, "latexPost": "\\end{document}",
         "tags": [], "vers": [], "req": [[0, "any", [0]]]]
    }

    static func clozeModel(deck: Int64, mod: Int64) -> [String: Any] {
        ["id": clozeModelID, "name": "Engram 빈칸", "type": 1, "mod": mod, "usn": -1, "sortf": 0, "did": deck,
         "tmpls": [["name": "Cloze", "ord": 0, "qfmt": "{{cloze:Text}}", "afmt": "{{cloze:Text}}<br>{{Back Extra}}",
                    "did": NSNull(), "bqfmt": "", "bafmt": ""]],
         "flds": [field("Text", 0), field("Back Extra", 1)], "css": css, "latexPre": latexPre,
         "latexPost": "\\end{document}", "tags": [], "vers": []]
    }
}

// MARK: - 덱 문서 PDF

/// 가져온 덱의 카드를 차례로 적은 PDF (맥·iPad 같이, CoreText 로). 카드마다 어느 쪽에 있는지 돌려준다.
enum DeckPDF {
    static let size = CGSize(width: 595, height: 842)
    static let margin: CGFloat = 56

    struct Result {
        let data: Data
        /// 항목마다 쪽 번호 (0부터)
        let pages: [Int]
        let pageCount: Int
    }

    static func make(title: String, entries: [(title: String, detail: String)]) -> Result? {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        let width = size.width - margin * 2
        let bottom = margin
        var y = size.height - margin
        var page = 0
        var pages: [Int] = []
        ctx.beginPDFPage(nil)

        func draw(_ text: NSAttributedString) -> Bool {
            let setter = CTFramesetterCreateWithAttributedString(text)
            let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil,
                                                                   CGSize(width: width, height: .greatestFiniteMagnitude), nil)
            let h = ceil(fit.height) + 2
            if y - h < bottom, y < size.height - margin {
                ctx.endPDFPage()
                ctx.beginPDFPage(nil)
                page += 1
                y = size.height - margin
            }
            let height = min(h, y - bottom)
            let path = CGPath(rect: CGRect(x: margin, y: y - height, width: width, height: height), transform: nil)
            CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil), ctx)
            y -= height
            return true
        }

        _ = draw(attributed(title, size: 20, bold: true, gray: 0.1))
        y -= 18
        for (i, entry) in entries.enumerated() {
            let text = NSMutableAttributedString(attributedString:
                attributed("\(i + 1). " + clip(entry.title), size: 12.5, bold: true, gray: 0.1))
            if !entry.detail.isEmpty {
                text.append(attributed("\n" + clip(entry.detail), size: 11.5, bold: false, gray: 0.35))
            }
            _ = draw(text)
            pages.append(page)
            y -= 12
        }
        ctx.endPDFPage()
        ctx.closePDF()
        return Result(data: data as Data, pages: pages, pageCount: page + 1)
    }

    /// 글꼴은 크기·굵기마다 한 번만 만든다 (항목마다 만들면 큰 덱에서 눈에 띄게 느리다)
    enum Fonts {
        private static let lock = NSLock()
        nonisolated(unsafe) private static var cache: [String: CTFont] = [:]

        static func font(size: CGFloat, bold: Bool) -> CTFont {
            let key = "\(size)-\(bold)"
            lock.lock()
            defer { lock.unlock() }
            if let f = cache[key] { return f }
            // 이름 있는 한글 글꼴을 쓴다. 시스템 UI 글꼴(.AppleSDGothicNeoI-…)로 쓰면 PDFKit 이 글자를 읽을 때
            // 글꼴을 이름으로 못 찾아 쪽마다 로그를 수천 줄 남기고 두 배쯤 느려진다 (카드 후보 찾기).
            let name = bold ? "AppleSDGothicNeo-Bold" : "AppleSDGothicNeo-Regular"
            let named = CTFontCreateWithName(name as CFString, size, nil)
            let f = CTFontCopyPostScriptName(named) as String == name ? named
                : CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, "ko" as CFString)
                ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
            cache[key] = f
            return f
        }
    }

    /// 한 항목이 쪽을 넘지 않게
    static func clip(_ s: String) -> String {
        s.count > 1200 ? String(s.prefix(1200)) + "…" : s
    }

    static func attributed(_ s: String, size: CGFloat, bold: Bool, gray: CGFloat) -> NSAttributedString {
        let font = Fonts.font(size: size, bold: bold)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1),
        ]
        return NSAttributedString(string: s, attributes: attrs)
    }
}
