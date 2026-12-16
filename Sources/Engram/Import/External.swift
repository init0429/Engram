import AppKit
import PDFKit

/// 다른 프로그램을 빌려서 변환하는 경우 (LibreOffice, Keynote·Pages·Numbers, 압축 풀기)
enum External {
    static func scratchDirectory() throws -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Engram/convert", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func run(_ executable: URL, _ arguments: [String], timeout: TimeInterval) async throws -> (status: Int32, output: String) {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.terminationHandler = { finished in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: (finished.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
        }
    }

    // MARK: LibreOffice

    static var libreOffice: URL? {
        var apps = [
            URL(fileURLWithPath: "/Applications/LibreOffice.app"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/LibreOffice.app"),
        ]
        if let found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.libreoffice.script") {
            apps.insert(found, at: 0)
        }
        for app in apps {
            let exe = app.appendingPathComponent("Contents/MacOS/soffice")
            if FileManager.default.isExecutableFile(atPath: exe.path) { return exe }
        }
        return nil
    }

    static func convertWithLibreOffice(_ source: URL) async throws -> PDFDocument {
        guard let soffice = libreOffice else {
            throw ImportError.needsLibreOffice(source.pathExtension.uppercased())
        }
        let work = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: work) }

        // LibreOffice 를 이미 켜 두었어도 변환이 되도록 따로 쓰는 설정 폴더
        let profile = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Engram/lo-profile", isDirectory: true)
        try? FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)

        let arguments = [
            "-env:UserInstallation=\(profile.absoluteString)",
            "--headless", "--norestore", "--nolockcheck",
            "--convert-to", "pdf", "--outdir", work.path, source.path,
        ]
        let result = try await run(soffice, arguments, timeout: 240)
        let output = work.appendingPathComponent(source.deletingPathExtension().lastPathComponent + ".pdf")
        guard let data = try? Data(contentsOf: output), let doc = PDFDocument(data: data), doc.pageCount > 0 else {
            let detail = result.output.split(separator: "\n").suffix(2).joined(separator: " ")
            throw ImportError.failed(detail.isEmpty ? "LibreOffice가 PDF를 만들지 못했어요." : "LibreOffice: \(detail)")
        }
        return doc
    }

    // MARK: Keynote · Pages · Numbers

    static func iWorkApp(for url: URL) -> (name: String, bundleID: String)? {
        switch url.pathExtension.lowercased() {
        case "key": return ("Keynote", "com.apple.iWork.Keynote")
        case "pages": return ("Pages", "com.apple.iWork.Pages")
        case "numbers": return ("Numbers", "com.apple.iWork.Numbers")
        default: return nil
        }
    }

    static func convertWithIWork(_ source: URL) async throws -> PDFDocument {
        guard let app = iWorkApp(for: source) else { throw ImportError.unreadable(source.lastPathComponent) }
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) != nil else {
            throw ImportError.needsApp(app.name)
        }
        let work = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let output = work.appendingPathComponent("export.pdf")

        func quoted(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        }
        let script = """
        with timeout of 300 seconds
            tell application "\(app.name)"
                set theDoc to open (POSIX file "\(quoted(source.path))")
                export theDoc to (POSIX file "\(quoted(output.path))") as PDF
                close theDoc saving no
            end tell
        end timeout
        """
        _ = try await run(URL(fileURLWithPath: "/usr/bin/osascript"), ["-e", script], timeout: 320)
        guard let data = try? Data(contentsOf: output), let doc = PDFDocument(data: data), doc.pageCount > 0 else {
            throw ImportError.needsApp(app.name)
        }
        return doc
    }

    // MARK: 압축 풀기

    static func unzip(_ archive: URL, to destination: URL) async throws {
        let result = try await run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-x", "-k", archive.path, destination.path], timeout: 120)
        guard result.status == 0 else { throw ImportError.unreadable(archive.lastPathComponent) }
    }
}
