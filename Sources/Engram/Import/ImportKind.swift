import AppKit
import UniformTypeIdentifiers

/// 열 수 있는 파일 종류. PDF 가 아닌 파일은 가져올 때 공부용 PDF 로 바꿔 둔다.
/// Keynote·Pages·Numbers 는 바꾸지 않는다: 그 앱에서 PDF 로 내보내라고 안내한다 (v0.8).
/// `.iwork` 는 그 안내와, 예전 버전에서 이미 바꿔 둔 문서를 알아보는 데만 쓴다.
enum ImportKind: String, Codable, CaseIterable {
    case pdf, images, plainText, sourceCode, markdown, richText, web, epub, office, iwork

    var extensions: [String] {
        switch self {
        case .pdf: return ["pdf"]
        case .images: return ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp"]
        case .plainText: return ["txt", "text", "log", "csv", "tsv"]
        case .sourceCode:
            return ["swift", "py", "c", "h", "cpp", "hpp", "cc", "cxx", "m", "mm", "java", "kt", "kts",
                    "js", "mjs", "cjs", "ts", "tsx", "jsx", "go", "rs", "rb", "php", "cs", "sh", "zsh", "bash",
                    "sql", "json", "yaml", "yml", "toml", "xml", "css", "scss", "asm", "s", "nasm", "lua",
                    "r", "dart", "scala", "hs", "ex", "exs", "pl", "vue", "svelte", "ini", "cfg", "conf", "gradle"]
        case .markdown: return ["md", "markdown", "mdown", "mkd"]
        case .richText: return ["docx", "doc", "odt", "rtf", "rtfd"]
        case .web: return ["html", "htm", "xhtml", "webarchive"]
        case .epub: return ["epub"]
        case .office: return ["pptx", "ppt", "pps", "ppsx", "xlsx", "xls", "ods", "odp", "odg", "hwp"]
        case .iwork: return ["key", "pages", "numbers"]
        }
    }

    var label: String {
        switch self {
        case .pdf: return "PDF"
        case .images: return "사진, 스크린샷"
        case .plainText: return "텍스트"
        case .sourceCode: return "소스 코드"
        case .markdown: return "마크다운"
        case .richText: return "Word, RTF"
        case .web: return "웹 페이지"
        case .epub: return "전자책"
        case .office: return "PPT, 엑셀, 한글"
        case .iwork: return "Keynote, Pages, Numbers"
        }
    }

    var symbol: String {
        switch self {
        case .pdf: return "doc.richtext"
        case .images: return "photo"
        case .plainText: return "doc.plaintext"
        case .sourceCode: return "chevron.left.forwardslash.chevron.right"
        case .markdown: return "text.alignleft"
        case .richText: return "doc.text"
        case .web: return "globe"
        case .epub: return "book.closed"
        case .office: return "doc.on.doc"
        case .iwork: return "doc.on.doc.fill"
        }
    }

    /// Engram 이 직접 PDF 로 바꾸는 형식인지 (iWork 는 그 앱에서 PDF 로 내보내야 한다)
    var convertible: Bool { self != .iwork }

    /// Keynote·Pages·Numbers 파일이면 그 앱 이름
    static func iWorkAppName(for url: URL) -> String? {
        switch url.pathExtension.lowercased() {
        case "key": return "Keynote"
        case "pages": return "Pages"
        case "numbers": return "Numbers"
        default: return nil
        }
    }

    private static let byExtension: [String: ImportKind] = {
        var map: [String: ImportKind] = [:]
        for kind in ImportKind.allCases {
            for ext in kind.extensions where map[ext] == nil { map[ext] = kind }
        }
        return map
    }()

    static func of(_ url: URL) -> ImportKind? {
        byExtension[url.pathExtension.lowercased()]
    }

    /// 파일 열기 창에서 고를 수 있는 형식
    static var contentTypes: [UTType] {
        var seen = Set<String>()
        var out: [UTType] = [.pdf]
        seen.insert(UTType.pdf.identifier)
        for kind in ImportKind.allCases {
            for ext in kind.extensions {
                if let type = UTType(filenameExtension: ext), seen.insert(type.identifier).inserted {
                    out.append(type)
                }
            }
        }
        return out
    }
}

enum ImportError: LocalizedError {
    case unreadable(String)
    case empty(String)
    case needsLibreOffice(String)
    /// Keynote·Pages·Numbers: 그 앱에서 PDF 로 내보내야 한다
    case exportFromIWork(String)
    case failed(String)
    case sourceMissing

    static let libreOfficeDownload = URL(string: "https://www.libreoffice.org/download/download-libreoffice/")!

    var errorDescription: String? {
        switch self {
        case .unreadable(let name):
            return "\(name) 파일을 읽지 못했어요."
        case .empty(let name):
            return "\(name)에서 가져올 내용이 없어요."
        case .needsLibreOffice(let ext):
            return "\(ext) 파일을 열려면 LibreOffice(무료)가 필요해요. 설치한 다음 이 파일을 다시 열어 주세요. 설치하기 어렵다면 원래 앱에서 PDF로 저장해서 열어도 돼요."
        case .exportFromIWork(let app):
            return "\(app) 파일은 바로 열 수 없어요. \(app)에서 파일 > 내보내기 > PDF…로 저장한 다음, 그 PDF를 Engram에서 열어 주세요."
        case .failed(let detail):
            return "변환하지 못했어요. \(detail)"
        case .sourceMissing:
            return "원본 파일을 찾을 수 없어요. 옮겼거나 지웠을 수 있어요."
        }
    }

    var wantsLibreOffice: Bool {
        if case .needsLibreOffice = self { return true }
        return false
    }
}
