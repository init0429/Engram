import Compression
import Foundation

/// 작은 ZIP 읽기·쓰기 (전체 백업, Anki .apkg). 저장(0)과 deflate(8)만 하고 ZIP64 는 하지 않는다 (4GB 까지).
/// 파일 하나씩 디스크에서 읽고 써서, 큰 백업도 한꺼번에 메모리에 올리지 않는다.
public enum ZipArchive {
    public enum Failure: LocalizedError, Equatable {
        case notZip
        case tooLarge
        case unsupported(String)
        case corrupt(String)

        public var errorDescription: String? {
            switch self {
            case .notZip: return "ZIP 파일이 아니에요."
            case .tooLarge: return "4GB가 넘는 파일은 묶을 수 없어요."
            case .unsupported(let what): return "읽을 수 없는 압축 방식이에요 (\(what))."
            case .corrupt(let what): return "파일이 손상됐어요 (\(what))."
            }
        }
    }

    // MARK: 쓰기

    /// 파일에 차례로 써 나간다. finish() 를 불러야 끝난다.
    public final class Writer {
        private let handle: FileHandle
        private var offset: UInt64 = 0
        private var central = Data()
        private var count = 0
        private var closed = false
        private let stamp: (time: UInt16, date: UInt16)

        public init(url: URL, date: Date = Date()) throws {
            FileManager.default.createFile(atPath: url.path, contents: nil)
            handle = try FileHandle(forWritingTo: url)
            stamp = ZipArchive.dosStamp(date)
        }

        deinit { if !closed { try? handle.close() } }

        /// compress: 이미 압축된 파일(PDF, 그림)은 false 가 빠르다
        public func add(_ name: String, data: Data, compress: Bool = true) throws {
            guard data.count < Int(UInt32.max) else { throw Failure.tooLarge }
            let crc = ZipArchive.crc32(data)
            var method: UInt16 = 0
            var body = data
            if compress, data.count > 64, let packed = ZipArchive.deflate(data), packed.count < data.count {
                method = 8
                body = packed
            }
            let nameData = Data(name.utf8)
            guard offset + UInt64(30 + nameData.count + body.count) < UInt64(UInt32.max) else { throw Failure.tooLarge }

            var local = Data()
            local.le32(0x0403_4b50)
            local.le16(20)                // 풀 때 필요한 버전
            local.le16(0x0800)            // 이름이 UTF-8
            local.le16(method)
            local.le16(stamp.time)
            local.le16(stamp.date)
            local.le32(crc)
            local.le32(UInt32(body.count))
            local.le32(UInt32(data.count))
            local.le16(UInt16(nameData.count))
            local.le16(0)
            local.append(nameData)
            try handle.write(contentsOf: local)
            try handle.write(contentsOf: body)

            var entry = Data()
            entry.le32(0x0201_4b50)
            entry.le16(20)                // 만든 버전
            entry.le16(20)
            entry.le16(0x0800)
            entry.le16(method)
            entry.le16(stamp.time)
            entry.le16(stamp.date)
            entry.le32(crc)
            entry.le32(UInt32(body.count))
            entry.le32(UInt32(data.count))
            entry.le16(UInt16(nameData.count))
            entry.le16(0)                 // extra
            entry.le16(0)                 // comment
            entry.le16(0)                 // disk
            entry.le16(0)                 // 내부 속성
            entry.le32(0)                 // 외부 속성
            entry.le32(UInt32(offset))
            entry.append(nameData)
            central.append(entry)

            offset += UInt64(local.count + body.count)
            count += 1
            guard count < Int(UInt16.max) else { throw Failure.tooLarge }
        }

        public func finish() throws {
            guard offset + UInt64(central.count) < UInt64(UInt32.max) else { throw Failure.tooLarge }
            var end = Data()
            end.le32(0x0605_4b50)
            end.le16(0)
            end.le16(0)
            end.le16(UInt16(count))
            end.le16(UInt16(count))
            end.le32(UInt32(central.count))
            end.le32(UInt32(offset))
            end.le16(0)
            try handle.write(contentsOf: central)
            try handle.write(contentsOf: end)
            closed = true
            try handle.close()
        }
    }

    // MARK: 읽기

    public struct Entry: Equatable {
        public let name: String
        public let method: UInt16
        public let crc: UInt32
        public let compressedSize: Int
        public let size: Int
        let localOffset: UInt64
    }

    /// 묶음 안 파일 목록을 보고, 하나씩 꺼낸다
    public final class Reader {
        public let entries: [Entry]
        private let handle: FileHandle
        private let fileSize: UInt64

        public init(url: URL) throws {
            handle = try FileHandle(forReadingFrom: url)
            fileSize = try handle.seekToEnd()
            // 끝 레코드는 마지막 22바이트 + 주석(최대 64KB) 안에 있다
            let tail = min(fileSize, 22 + 65_535)
            try handle.seek(toOffset: fileSize - tail)
            let end = try handle.read(upToCount: Int(tail)) ?? Data()
            guard let at = Reader.findEnd(end) else { throw Failure.notZip }
            let total = Int(end.u16(at + 10))
            let size = Int(end.u32(at + 12))
            let start = UInt64(end.u32(at + 16))
            guard start + UInt64(size) <= fileSize else { throw Failure.corrupt("목록") }
            try handle.seek(toOffset: start)
            let dir = try handle.read(upToCount: size) ?? Data()
            var list: [Entry] = []
            var p = 0
            for _ in 0..<total {
                guard p + 46 <= dir.count, dir.u32(p) == 0x0201_4b50 else { throw Failure.corrupt("목록") }
                let nameLen = Int(dir.u16(p + 28)), extra = Int(dir.u16(p + 30)), comment = Int(dir.u16(p + 32))
                guard p + 46 + nameLen <= dir.count else { throw Failure.corrupt("이름") }
                let nameData = dir.subdata(in: (dir.startIndex + p + 46)..<(dir.startIndex + p + 46 + nameLen))
                let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
                list.append(Entry(name: name, method: dir.u16(p + 10), crc: dir.u32(p + 16),
                                  compressedSize: Int(dir.u32(p + 20)), size: Int(dir.u32(p + 24)),
                                  localOffset: UInt64(dir.u32(p + 42))))
                p += 46 + nameLen + extra + comment
            }
            entries = list
        }

        deinit { try? handle.close() }

        public func entry(named name: String) -> Entry? {
            entries.first { $0.name == name }
        }

        public func data(_ name: String) throws -> Data? {
            guard let e = entry(named: name) else { return nil }
            return try data(for: e)
        }

        public func data(for e: Entry) throws -> Data {
            try handle.seek(toOffset: e.localOffset)
            guard let head = try handle.read(upToCount: 30), head.count == 30, head.u32(0) == 0x0403_4b50 else {
                throw Failure.corrupt(e.name)
            }
            let skip = UInt64(head.u16(26)) + UInt64(head.u16(28))
            try handle.seek(toOffset: e.localOffset + 30 + skip)
            let body = try handle.read(upToCount: e.compressedSize) ?? Data()
            guard body.count == e.compressedSize else { throw Failure.corrupt(e.name) }
            let out: Data
            switch e.method {
            case 0: out = body
            case 8:
                guard let inflated = ZipArchive.inflate(body, size: e.size) else { throw Failure.corrupt(e.name) }
                out = inflated
            default:
                throw Failure.unsupported("방식 \(e.method)")
            }
            guard out.count == e.size, ZipArchive.crc32(out) == e.crc else { throw Failure.corrupt(e.name) }
            return out
        }

        static func findEnd(_ d: Data) -> Int? {
            guard d.count >= 22 else { return nil }
            var i = d.count - 22
            while i >= 0 {
                if d.u32(i) == 0x0605_4b50 { return i }
                i -= 1
            }
            return nil
        }
    }

    // MARK: 압축·검사

    /// raw deflate (zlib 머리 없이). 실패하면 nil.
    static func deflate(_ data: Data) -> Data? {
        let capacity = data.count + data.count / 8 + 1024
        var out = Data(count: capacity)
        let n = out.withUnsafeMutableBytes { dst -> Int in
            data.withUnsafeBytes { src -> Int in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n > 0 else { return nil }
        out.count = n
        return out
    }

    static func inflate(_ data: Data, size: Int) -> Data? {
        if size == 0 { return Data() }
        guard !data.isEmpty else { return nil }
        var out = Data(count: size)
        let n = out.withUnsafeMutableBytes { dst -> Int in
            data.withUnsafeBytes { src -> Int in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n == size else { return nil }
        return out
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        let table = crcTable
        data.withUnsafeBytes { raw in
            for b in raw.bindMemory(to: UInt8.self) {
                c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8)
            }
        }
        return c ^ 0xFFFF_FFFF
    }

    static func dosStamp(_ date: Date) -> (time: UInt16, date: UInt16) {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        // 한 줄로 쓰면 예전 Swift(CI) 가 타입 검사를 제때 못 끝낸다
        let hour: Int = c.hour ?? 0
        let minute: Int = c.minute ?? 0
        let second: Int = c.second ?? 0
        let year: Int = min(127, max(0, (c.year ?? 1980) - 1980))
        let month: Int = c.month ?? 1
        let dayOfMonth: Int = c.day ?? 1
        let timeBits: Int = (hour << 11) | (minute << 5) | (second / 2)
        let dateBits: Int = (year << 9) | (month << 5) | dayOfMonth
        return (UInt16(truncatingIfNeeded: timeBits), UInt16(truncatingIfNeeded: dateBits))
    }
}

extension Data {
    mutating func le16(_ v: UInt16) {
        append(UInt8(v & 0xFF))
        append(UInt8(v >> 8))
    }

    mutating func le32(_ v: UInt32) {
        for s in stride(from: 0, to: 32, by: 8) { append(UInt8((v >> UInt32(s)) & 0xFF)) }
    }

    func u16(_ i: Int) -> UInt16 {
        let b = startIndex + i
        return UInt16(self[b]) | UInt16(self[b + 1]) << 8
    }

    func u32(_ i: Int) -> UInt32 {
        let b = startIndex + i
        let b0: UInt32 = UInt32(self[b])
        let b1: UInt32 = UInt32(self[b + 1]) << 8
        let b2: UInt32 = UInt32(self[b + 2]) << 16
        let b3: UInt32 = UInt32(self[b + 3]) << 24
        return b0 | b1 | b2 | b3
    }
}
