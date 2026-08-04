import Foundation

enum FundImportantEventKind: String, Codable, Sendable {
    case contract
    case manager
    case tradingRestriction
    case dividend
    case fee
    case valuation
    case periodicReport

    var displayName: String {
        switch self {
        case .contract: "合同重大事项"
        case .manager: "基金经理变更"
        case .tradingRestriction: "申赎状态"
        case .dividend: "分红"
        case .fee: "费率调整"
        case .valuation: "估值调整"
        case .periodicReport: "定期报告"
        }
    }
}

enum FundImportantEventSeverity: String, Codable, Sendable {
    case critical
    case important
    case attention

    var displayName: String {
        switch self {
        case .critical: "紧急"
        case .important: "重要"
        case .attention: "关注"
        }
    }
}

struct FundImportantEvent: Codable, Identifiable, Sendable {
    let id: String
    let fundCode: String
    let fundName: String
    let title: String
    let kind: FundImportantEventKind
    let severity: FundImportantEventSeverity
    let publishedAt: Date
    let sourceName: String
    let sourceURL: URL?
    var isRead: Bool
}

struct FundImportantEventSnapshot: Codable, Sendable {
    let initializedAt: Date
    let lastCheckedAt: Date
    var events: [FundImportantEvent]
}

struct FundEventClassification: Equatable, Sendable {
    let kind: FundImportantEventKind
    let severity: FundImportantEventSeverity
}

enum FundImportantEventClassifier {
    static func classify(title rawTitle: String, category: Int) -> FundEventClassification? {
        let title = normalized(rawTitle)

        if containsAny(title, [
            "终止基金合同", "基金合同终止", "进入清算", "基金财产清算",
            "基金份额持有人大会", "持有人大会", "基金合并", "基金转型"
        ]) {
            let severity: FundImportantEventSeverity =
                containsAny(title, ["终止", "清算", "暂停运作"]) ? .critical : .important
            return FundEventClassification(kind: .contract, severity: severity)
        }

        if title.contains("基金经理"),
           containsAny(title, ["变更", "增聘", "解聘", "离任", "卸任", "任职"]) {
            return FundEventClassification(kind: .manager, severity: .important)
        }

        if containsAny(title, ["暂停赎回", "暂停申购、赎回", "延缓支付赎回", "拒绝赎回"]) {
            return FundEventClassification(kind: .tradingRestriction, severity: .critical)
        }
        if containsAny(title, [
            "暂停申购", "暂停转换", "限制大额", "大额申购", "大额转换",
            "恢复申购", "恢复赎回", "开放申购", "开放赎回", "定期定额投资业务"
        ]) {
            return FundEventClassification(kind: .tradingRestriction, severity: .important)
        }

        if category == 2 || containsAny(title, ["分红公告", "收益分配公告", "基金分红"]) {
            return FundEventClassification(kind: .dividend, severity: .attention)
        }

        if containsAny(title, [
            "调整管理费率", "降低管理费率", "调整托管费率", "降低托管费率",
            "调整销售服务费率", "降低销售服务费率"
        ]) {
            return FundEventClassification(kind: .fee, severity: .important)
        }

        if containsAny(title, ["估值调整", "估值方法变更"]) {
            return FundEventClassification(kind: .valuation, severity: .attention)
        }

        if category == 3,
           containsAny(title, ["季度报告", "年度报告", "中期报告", "半年度报告"]) {
            return FundEventClassification(kind: .periodicReport, severity: .attention)
        }

        return nil
    }

    private static func normalized(_ value: String) -> String {
        value.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
    }

    private static func containsAny(_ value: String, _ keywords: [String]) -> Bool {
        keywords.contains { value.contains($0) }
    }
}

enum FundImportantEventMerger {
    struct Result: Sendable {
        let snapshot: FundImportantEventSnapshot
        let newNotifiableEvents: [FundImportantEvent]
    }

    static func merge(
        fetched: [FundImportantEvent],
        existing: FundImportantEventSnapshot?,
        now: Date,
        retentionDays: Int = 180,
        maximumCount: Int = 300
    ) -> Result {
        let cutoff = now.addingTimeInterval(TimeInterval(-retentionDays * 24 * 60 * 60))
        let priorRead = Dictionary(
            uniqueKeysWithValues: (existing?.events ?? []).map { ($0.id, $0.isRead) }
        )
        let priorIDs = Set(priorRead.keys)
        let firstSync = existing == nil
        let notificationCutoff = existing?.lastCheckedAt.addingTimeInterval(-6 * 60 * 60)

        var combined = Dictionary(
            uniqueKeysWithValues: (existing?.events ?? []).map { ($0.id, $0) }
        )
        var newNotifiable: [FundImportantEvent] = []

        for var event in fetched {
            if let wasRead = priorRead[event.id] {
                event.isRead = wasRead
            } else {
                event.isRead = firstSync || event.publishedAt < (notificationCutoff ?? .distantPast)
                if !firstSync,
                   event.severity != .attention,
                   event.publishedAt >= (notificationCutoff ?? .distantPast) {
                    newNotifiable.append(event)
                }
            }
            combined[event.id] = event
        }

        let events = combined.values
            .filter { $0.publishedAt >= cutoff }
            .sorted {
                if $0.publishedAt != $1.publishedAt { return $0.publishedAt > $1.publishedAt }
                return $0.id > $1.id
            }
            .prefix(maximumCount)

        return Result(
            snapshot: FundImportantEventSnapshot(
                initializedAt: existing?.initializedAt ?? now,
                lastCheckedAt: now,
                events: Array(events)
            ),
            newNotifiableEvents: newNotifiable
                .filter { !priorIDs.contains($0.id) }
                .sorted { $0.publishedAt > $1.publishedAt }
        )
    }
}

final class FundImportantEventService: @unchecked Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetch(holdings: [Holding]) async -> (events: [FundImportantEvent], errors: [String]) {
        await withTaskGroup(
            of: (String, Result<[FundImportantEvent], Error>).self,
            returning: (events: [FundImportantEvent], errors: [String]).self
        ) { group in
            for holding in holdings {
                group.addTask { [self] in
                    do {
                        return (holding.code, .success(try await fetch(holding: holding)))
                    } catch {
                        return (holding.code, .failure(error))
                    }
                }
            }

            var events: [FundImportantEvent] = []
            var errors: [String] = []
            for await (code, result) in group {
                switch result {
                case let .success(fetched):
                    events.append(contentsOf: fetched)
                case let .failure(error):
                    errors.append("\(code)：\(error.localizedDescription)")
                }
            }
            return (events, errors)
        }
    }

    private func fetch(holding: Holding) async throws -> [FundImportantEvent] {
        var components = URLComponents(string: "https://api.fund.eastmoney.com/f10/JJGG")
        components?.queryItems = [
            URLQueryItem(name: "fundcode", value: holding.code),
            URLQueryItem(name: "pageIndex", value: "1"),
            URLQueryItem(name: "pageSize", value: "100"),
            URLQueryItem(name: "type", value: "0")
        ]
        guard let url = components?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue(
            "https://fundf10.eastmoney.com/jjgg_\(holding.code).html",
            forHTTPHeaderField: "Referer"
        )
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["Data"] as? [[String: Any]] else {
            throw URLError(.cannotParseResponse)
        }

        return rows.compactMap { row in
            guard let id = string(row["ID"]),
                  let title = string(row["TITLE"]) ?? string(row["ShortTitle"]),
                  let category = integer(row["NEWCATEGORY"]),
                  let publishedAt = parseDate(string(row["PUBLISHDATE"]) ?? string(row["PUBLISHDATEDesc"])),
                  let classification = FundImportantEventClassifier.classify(
                    title: title,
                    category: category
                  ) else {
                return nil
            }
            return FundImportantEvent(
                id: id,
                fundCode: holding.code,
                fundName: holding.name,
                title: title,
                kind: classification.kind,
                severity: classification.severity,
                publishedAt: publishedAt,
                sourceName: "东方财富基金公告",
                sourceURL: URL(string: "https://pdf.dfcfw.com/pdf/H2_\(id)_1.pdf"),
                isRead: false
            )
        }
    }

    private func string(_ value: Any?) -> String? {
        if let value = value as? String, !value.isEmpty { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }

    private func integer(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) }
        return nil
    }

    private func parseDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let normalized = String(value.prefix(19)).replacingOccurrences(of: "T", with: " ")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = normalized.count >= 19 ? "yyyy-MM-dd HH:mm:ss" : "yyyy-MM-dd"
        return formatter.date(from: normalized)
    }
}
