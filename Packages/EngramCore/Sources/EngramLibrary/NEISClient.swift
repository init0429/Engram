import Foundation
import EngramCore

/// 나이스 교육정보 개방 포털에서 학교를 찾고 학사일정을 받는다.
///
/// 인증키 없이 부르면 한 번에 5건까지만 준다. 학교 찾기에는 충분하지만, 학사일정은 한 해에 300건이 넘어서
/// 인증키가 있어야 한다. 키는 (1) 사용자가 설정에 넣은 키, (2) 빌드할 때 넣은 키(Info.plist `EngramNEISKey`) 순서로 쓴다.
/// 보내는 것은 학교 이름과 학교 코드, 날짜뿐이다.
public struct NEISClient: Sendable {
    public enum Failure: Error, Equatable {
        /// 학사일정을 다 받으려면 인증키가 필요하다
        case needsKey
        case service(String)
        case network(String)
    }

    public var key: String?
    public var session: URLSession

    public init(key: String? = NEISClient.configuredKey, session: URLSession = .shared) {
        let k = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.key = (k?.isEmpty ?? true) ? nil : k
        self.session = session
    }

    /// 사용자 키가 있으면 그것, 없으면 빌드할 때 넣은 키
    public static var configuredKey: String? {
        let user = StudySettings.shared.neisKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !user.isEmpty { return user }
        let built = (Bundle.main.object(forInfoDictionaryKey: "EngramNEISKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return built.isEmpty ? nil : built
    }

    private var pageSize: Int { key == nil ? 5 : 100 }

    func url(_ service: String, _ query: [String: String], page: Int) -> URL {
        var c = URLComponents(string: NEIS.base + service)!
        var items = [URLQueryItem(name: "Type", value: "json"),
                     URLQueryItem(name: "pIndex", value: String(page)),
                     URLQueryItem(name: "pSize", value: String(pageSize))]
        if let key { items.append(URLQueryItem(name: "KEY", value: key)) }
        items += query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        c.queryItems = items
        return c.url!
    }

    private func fetch<Row: Decodable>(_ service: String, _ query: [String: String], page: Int,
                                       as: Row.Type) async throws -> NEIS.Page<Row> {
        let data: Data
        do {
            (data, _) = try await session.data(from: url(service, query, page: page))
        } catch {
            throw Failure.network(error.localizedDescription)
        }
        do {
            return try NEIS.page(data, service: service, as: Row.self)
        } catch NEIS.ResponseError.service(let code, let message) {
            throw Failure.service("\(message) (\(code))")
        } catch {
            throw Failure.service("응답을 읽지 못했어요")
        }
    }

    /// 이름으로 학교 찾기 (중·고등학교만)
    public func searchSchools(_ name: String) async throws -> [School] {
        let q = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let page = try await fetch("schoolInfo", ["SCHUL_NM": q], page: 1, as: NEIS.SchoolRow.self)
        return page.rows.map(\.school).filter { $0.kind.contains("중학교") || $0.kind.contains("고등학교") }
    }

    /// 한 학년도 학사일정 전체. 인증키가 없어서 다 못 받으면 `.needsKey`.
    public func events(for school: School, from: String, to: String) async throws -> [SchoolEvent] {
        let query = ["ATPT_OFCDC_SC_CODE": school.officeCode, "SD_SCHUL_CODE": school.code,
                     "AA_FROM_YMD": from, "AA_TO_YMD": to]
        var events: [SchoolEvent] = []
        var page = 1
        while true {
            let p = try await fetch("SchoolSchedule", query, page: page, as: NEIS.EventRow.self)
            events += p.rows.map(\.event)
            if events.count >= p.total || p.rows.isEmpty { break }
            if key == nil { throw Failure.needsKey }
            page += 1
            if page > 20 { break }
        }
        return events
    }
}
