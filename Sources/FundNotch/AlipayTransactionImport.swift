import Foundation
import ImageIO
import Vision

enum FundTransactionKind: String, Codable, Sendable {
    case buy
    case sell

    var title: String { self == .buy ? "买入" : "卖出" }
    var sign: Double { self == .buy ? 1 : -1 }
}

struct FundTransaction: Codable, Identifiable, Sendable {
    let id: UUID
    let dedupeKey: String
    let importedAt: Date
    let tradeDate: String?
    let code: String
    let name: String
    let kind: FundTransactionKind
    let confirmedAmount: Double?
    let confirmedShares: Double?
    let confirmedNAV: Double?
    let fee: Double?
    let sourceFileName: String
}

struct ParsedAlipayTransaction: Sendable {
    let kind: FundTransactionKind
    let rawFundName: String?
    let fundCode: String?
    let tradeDate: String?
    let confirmedAmount: Double?
    let confirmedShares: Double?
    let confirmedNAV: Double?
    let fee: Double?
}

struct TransactionHoldingChange: Sendable {
    let code: String
    let name: String
    let kind: FundTransactionKind
    let amount: Double
    let beforeValue: Double
    let afterValue: Double
}

struct TransactionImportPlan: Sendable {
    let transactions: [FundTransaction]
    let nextHoldings: [Holding]
    let changes: [TransactionHoldingChange]
    let duplicateCount: Int
    let issues: [String]
}

enum AlipayTransactionParser {
    static func parse(lines: [RecognizedLine]) -> ParsedAlipayTransaction? {
        let joined = lines.map(\.text).joined(separator: "\n")
        let normalizedJoined = normalize(joined)
        let kind: FundTransactionKind
        if ["卖出", "赎回"].contains(where: normalizedJoined.contains) {
            kind = .sell
        } else if ["买入", "申购", "定投"].contains(where: normalizedJoined.contains) {
            kind = .buy
        } else {
            return nil
        }

        let amountAliases = kind == .buy
            ? ["确认金额", "买入金额", "申请金额", "交易金额", "付款金额"]
            : ["确认金额", "赎回金额", "到账金额", "卖出金额"]
        let sharesAliases = kind == .buy
            ? ["确认份额", "买入份额", "申请份额"]
            : ["确认份额", "卖出份额", "赎回份额", "申请份额"]
        let amount = numericValue(for: amountAliases, lines: lines)
        let shares = numericValue(for: sharesAliases, lines: lines)
        let nav = numericValue(for: ["确认净值", "成交净值", "单位净值"], lines: lines)
        let fee = numericValue(for: ["手续费", "交易费用"], lines: lines)
        guard amount != nil || shares != nil else { return nil }

        return ParsedAlipayTransaction(
            kind: kind,
            rawFundName: fundName(in: lines),
            fundCode: fundCode(in: joined),
            tradeDate: tradeDate(in: joined),
            confirmedAmount: amount,
            confirmedShares: shares,
            confirmedNAV: nav,
            fee: fee
        )
    }

    private static func numericValue(
        for aliases: [String],
        lines: [RecognizedLine]
    ) -> Double? {
        for alias in aliases {
            guard let label = lines.first(where: { normalize($0.text).contains(alias) }) else {
                continue
            }
            let inline = normalize(label.text).replacingOccurrences(of: alias, with: "")
            if let value = ImportValueParser.number(from: inline), value >= 0 {
                return value
            }
            let nearby = lines
                .filter {
                    $0.text != label.text &&
                    abs($0.y - label.y) < 0.12 &&
                    abs($0.x - label.x) < 0.52
                }
                .sorted {
                    distance($0, label) < distance($1, label)
                }
            if let value = nearby.compactMap({ ImportValueParser.number(from: $0.text) })
                .first(where: { $0 >= 0 }) {
                return value
            }
        }
        return nil
    }

    private static func fundName(in lines: [RecognizedLine]) -> String? {
        let keywords = [
            "混合", "股票", "债券", "指数", "ETF", "联接", "QDII", "FOF",
            "策略", "成长", "科技", "新能源", "红利", "消费", "医药", "价值"
        ]
        let excluded = [
            "买入", "卖出", "申购", "赎回", "确认", "金额", "份额", "净值",
            "手续费", "交易记录", "交易详情"
        ]
        return lines
            .map(\.text)
            .filter { text in
                let value = normalize(text)
                return value.count >= 4 &&
                    keywords.contains(where: value.contains) &&
                    !excluded.contains(where: value.contains)
            }
            .max(by: { $0.count < $1.count })
    }

    private static func fundCode(in text: String) -> String? {
        firstMatch(pattern: #"(?<!\d)(\d{6})(?!\d)"#, text: text)
    }

    private static func tradeDate(in text: String) -> String? {
        let pattern = #"(20\d{2})[年./-](\d{1,2})[月./-](\d{1,2})[日]?(?:\s*(\d{1,2}):(\d{2}))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: text,
                range: NSRange(text.startIndex..., in: text)
              ),
              match.numberOfRanges >= 4,
              let yearRange = Range(match.range(at: 1), in: text),
              let monthRange = Range(match.range(at: 2), in: text),
              let dayRange = Range(match.range(at: 3), in: text),
              let month = Int(text[monthRange]),
              let day = Int(text[dayRange]) else {
            return nil
        }
        let date = "\(text[yearRange])-\(String(format: "%02d", month))-\(String(format: "%02d", day))"
        if match.numberOfRanges >= 6,
           let hourRange = Range(match.range(at: 4), in: text),
           let minuteRange = Range(match.range(at: 5), in: text),
           let hour = Int(text[hourRange]),
           let minute = Int(text[minuteRange]) {
            return "\(date) \(String(format: "%02d:%02d", hour, minute))"
        }
        return date
    }

    private static func firstMatch(
        pattern: String,
        text: String,
        captureWholeMatch: Bool = false
    ) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: text,
                range: NSRange(text.startIndex..., in: text)
              ) else {
            return nil
        }
        let index = captureWholeMatch ? 0 : min(1, match.numberOfRanges - 1)
        guard let range = Range(match.range(at: index), in: text) else { return nil }
        return String(text[range])
    }

    private static func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "：", with: "")
            .replacingOccurrences(of: ":", with: "")
    }

    private static func distance(_ lhs: RecognizedLine, _ rhs: RecognizedLine) -> Double {
        let x = lhs.x - rhs.x
        let y = lhs.y - rhs.y
        return x * x + y * y
    }
}

final class AlipayTransactionImporter: @unchecked Sendable {
    private let searchService = FundSearchService()

    func importTransactions(
        from imageURLs: [URL],
        knownHoldings: [Holding]
    ) async throws -> [FundTransaction] {
        var transactions: [FundTransaction] = []
        var failures: [String] = []
        for url in imageURLs {
            do {
                let lines = try recognizeLines(from: url)
                guard let parsed = AlipayTransactionParser.parse(lines: lines) else {
                    failures.append("\(url.lastPathComponent)：未识别到买入或卖出字段")
                    continue
                }
                let match = try await resolveFund(parsed: parsed, knownHoldings: knownHoldings)
                guard let match else {
                    failures.append("\(url.lastPathComponent)：无法确认基金名称或代码")
                    continue
                }
                let key = dedupeKey(parsed: parsed, code: match.code)
                transactions.append(
                    FundTransaction(
                        id: UUID(),
                        dedupeKey: key,
                        importedAt: Date(),
                        tradeDate: parsed.tradeDate,
                        code: match.code,
                        name: match.name,
                        kind: parsed.kind,
                        confirmedAmount: parsed.confirmedAmount,
                        confirmedShares: parsed.confirmedShares,
                        confirmedNAV: parsed.confirmedNAV,
                        fee: parsed.fee,
                        sourceFileName: url.lastPathComponent
                    )
                )
            } catch {
                failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        guard !transactions.isEmpty else {
            throw ImportError.noTransactions(failures)
        }
        return transactions
    }

    private func recognizeLines(from imageURL: URL) throws -> [RecognizedLine] {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImportError.imageLoadFailed
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return RecognizedLine(
                text: candidate.string.trimmingCharacters(in: .whitespacesAndNewlines),
                x: observation.boundingBox.midX,
                y: observation.boundingBox.midY
            )
        }
    }

    private func resolveFund(
        parsed: ParsedAlipayTransaction,
        knownHoldings: [Holding]
    ) async throws -> FundSearchMatch? {
        if let code = parsed.fundCode,
           let holding = knownHoldings.first(where: { $0.code == code }) {
            return FundSearchMatch(code: holding.code, name: holding.name)
        }
        if let rawName = parsed.rawFundName {
            let normalized = rawName.replacingOccurrences(of: " ", with: "")
            if let holding = knownHoldings.first(where: {
                $0.name.replacingOccurrences(of: " ", with: "").contains(normalized) ||
                    normalized.contains($0.name.replacingOccurrences(of: " ", with: ""))
            }) {
                return FundSearchMatch(code: holding.code, name: holding.name)
            }
            if let searched = try await searchService.searchBestMatch(for: rawName) {
                return searched
            }
        }
        if let code = parsed.fundCode {
            return FundSearchMatch(code: code, name: parsed.rawFundName ?? "基金 \(code)")
        }
        return nil
    }

    private func dedupeKey(parsed: ParsedAlipayTransaction, code: String) -> String {
        [
            code,
            parsed.kind.rawValue,
            parsed.tradeDate ?? "",
            parsed.confirmedAmount.map { String(format: "%.4f", $0) } ?? "",
            parsed.confirmedShares.map { String(format: "%.4f", $0) } ?? "",
            parsed.confirmedNAV.map { String(format: "%.6f", $0) } ?? ""
        ].joined(separator: "|")
    }

    enum ImportError: LocalizedError {
        case imageLoadFailed
        case noTransactions([String])

        var errorDescription: String? {
            switch self {
            case .imageLoadFailed:
                "图片读取失败"
            case let .noTransactions(failures):
                failures.isEmpty ? "没有识别到支付宝基金交易" : failures.joined(separator: "\n")
            }
        }
    }
}

enum FundTransactionPlanner {
    static func makePlan(
        imported: [FundTransaction],
        existing: [FundTransaction],
        holdings: [Holding],
        baselineCapturedAt: Date? = nil
    ) -> TransactionImportPlan {
        let existingKeys = Set(existing.map(\.dedupeKey))
        var seenKeys = existingKeys
        var accepted: [FundTransaction] = []
        var duplicateCount = 0
        for transaction in imported {
            if seenKeys.contains(transaction.dedupeKey) {
                duplicateCount += 1
            } else {
                accepted.append(transaction)
                seenKeys.insert(transaction.dedupeKey)
            }
        }

        accepted.sort {
            ($0.tradeDate ?? "9999-99-99", $0.sourceFileName) <
                ($1.tradeDate ?? "9999-99-99", $1.sourceFileName)
        }
        var next = Dictionary(uniqueKeysWithValues: holdings.map { ($0.code, $0) })
        var changes: [TransactionHoldingChange] = []
        var issues: [String] = []
        var appliedTransactions: [FundTransaction] = []
        for transaction in accepted {
            if let baselineCapturedAt {
                guard let tradeDate = transaction.tradeDate,
                      let parsedDate = shanghaiDate(tradeDate) else {
                    issues.append("\(transaction.name)：缺少交易日期，无法判断是否已包含在最近持仓快照中")
                    continue
                }
                let comparisonBaseline = transaction.tradeDate?.contains(":") == true
                    ? baselineCapturedAt
                    : startOfShanghaiDay(baselineCapturedAt)
                if parsedDate <= comparisonBaseline {
                    issues.append("\(transaction.name)：交易不晚于最近持仓快照，已跳过以避免重复计算")
                    continue
                }
            }
            let amount = resolvedAmount(transaction)
            guard amount > 0 else {
                issues.append("\(transaction.name)：缺少可用于更新持仓的金额")
                continue
            }
            let current = next[transaction.code]
            if transaction.kind == .sell, current == nil {
                issues.append("\(transaction.name)：当前持仓中不存在，无法应用卖出")
                continue
            }

            let beforeValue = current?.marketValue ?? 0
            let afterValue = max(0, beforeValue + transaction.kind.sign * amount)
            let beforeShares = current?.shares
            let afterShares: Double?
            if let beforeShares, let confirmedShares = transaction.confirmedShares {
                afterShares = max(0, beforeShares + transaction.kind.sign * confirmedShares)
            } else if current == nil, transaction.kind == .buy {
                afterShares = transaction.confirmedShares
            } else {
                afterShares = beforeShares
            }

            let beforeProfit = current?.holdingProfit ?? 0
            let afterProfit: Double
            if transaction.kind == .sell, beforeValue > 0 {
                afterProfit = beforeProfit * (afterValue / beforeValue)
            } else {
                afterProfit = beforeProfit
            }
            let beforeCost = current?.costAmount
            let afterCost: Double?
            if let beforeCost {
                afterCost = max(
                    0,
                    beforeCost + transaction.kind.sign * (
                        transaction.kind == .buy ? amount + (transaction.fee ?? 0) : amount
                    )
                )
            } else if current == nil, transaction.kind == .buy {
                afterCost = amount + (transaction.fee ?? 0)
            } else {
                afterCost = nil
            }

            if afterValue <= 0.005 {
                next.removeValue(forKey: transaction.code)
            } else {
                next[transaction.code] = Holding(
                    code: transaction.code,
                    name: transaction.name,
                    marketValue: afterValue,
                    holdingProfit: afterProfit,
                    shares: afterShares,
                    costAmount: afterCost
                )
            }
            changes.append(
                TransactionHoldingChange(
                    code: transaction.code,
                    name: transaction.name,
                    kind: transaction.kind,
                    amount: amount,
                    beforeValue: beforeValue,
                    afterValue: afterValue
                )
            )
            appliedTransactions.append(transaction)
        }

        return TransactionImportPlan(
            transactions: appliedTransactions,
            nextHoldings: next.values.sorted { $0.name < $1.name },
            changes: changes,
            duplicateCount: duplicateCount,
            issues: issues
        )
    }

    private static func resolvedAmount(_ transaction: FundTransaction) -> Double {
        if let amount = transaction.confirmedAmount { return amount }
        if let shares = transaction.confirmedShares, let nav = transaction.confirmedNAV {
            return shares * nav
        }
        return 0
    }

    private static func shanghaiDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = value.contains(":") ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd"
        return formatter.date(from: value)
    }

    private static func startOfShanghaiDay(_ date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar.startOfDay(for: date)
    }
}

enum FundTransactionStore {
    static func load() throws -> [FundTransaction] {
        let url = try storageURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try PersistenceStore.load(
            [FundTransaction].self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    static func save(_ transactions: [FundTransaction]) throws {
        try PersistenceStore.save(
            transactions,
            to: storageURL(),
            dateEncodingStrategy: .iso8601
        )
    }

    private static func storageURL() throws -> URL {
        try FileManager.default
            .url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            .appendingPathComponent("FundNotch/fund-transactions.json")
    }
}
