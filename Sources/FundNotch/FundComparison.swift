import Foundation

struct ETFResearchItem: Sendable {
    let code: String
    let name: String
    let theme: String
    let boardAliases: [String]
    let matchKeywords: [String]
    let isMainlineCandidate: Bool
}

enum ETFResearchUniverse {
    static let items: [ETFResearchItem] = broadItems + themeItems
    static let mainlineItems: [ETFResearchItem] = themeItems

    private static let broadItems: [ETFResearchItem] = [
        item("510300", "沪深300ETF", "沪深300", ["沪深300", "大盘蓝筹"]),
        item("510500", "中证500ETF", "中证500", ["中证500", "中盘"]),
        item("512100", "中证1000ETF", "中证1000", ["中证1000", "小盘"]),
        item("159915", "创业板ETF", "创业板", ["创业板", "成长"]),
        item("588000", "科创50ETF", "科创50", ["科创50", "科创板50"]),
        item("159920", "恒生ETF", "恒生指数", ["恒生指数", "港股大盘"]),
        item("513180", "恒生科技ETF", "恒生科技", ["恒生科技", "港股科技"]),
        item("513100", "纳指ETF", "纳斯达克100", ["纳斯达克100", "纳指100"]),
        item("513500", "标普500ETF", "标普500", ["标普500"]),
        item("511260", "十年国债ETF", "利率债", ["中债", "全债", "国债", "债券"]),
        item("511010", "国债ETF", "国债", ["中债综合", "国债", "债券"]),
        item("511880", "银华日利ETF", "现金管理", ["活期存款", "货币基金", "现金"])
    ]

    private static let themeItems: [ETFResearchItem] = [
        theme("512400", "有色金属ETF", "有色金属", ["有色金属", "工业金属", "小金属"]),
        theme("159870", "化工ETF", "基础化工", ["化学原料", "化学制品", "化纤行业"]),
        theme("515220", "煤炭ETF", "煤炭", ["煤炭行业"]),
        theme("512800", "银行ETF", "银行", ["银行"]),
        theme("512880", "证券ETF", "证券", ["证券"]),
        theme("512010", "医药ETF", "医药", ["化学制药", "中药", "生物制品"]),
        theme("159992", "创新药ETF", "创新药", ["创新药", "化学制药", "生物制品"]),
        theme("512480", "半导体ETF", "半导体", ["半导体"]),
        theme("515880", "通信ETF", "通信", ["通信设备", "通信服务"]),
        theme("159819", "人工智能ETF", "人工智能", ["人工智能", "软件开发", "计算机设备", "互联网服务"]),
        theme("516160", "新能源ETF", "新能源", ["新能源", "低碳", "碳中和", "电池", "光伏设备", "风电设备"]),
        theme("515030", "新能源车ETF", "新能源车", ["新能源车", "汽车整车", "汽车零部件"]),
        theme("159755", "电池ETF", "电池", ["电池"]),
        theme("512660", "军工ETF", "国防军工", ["军工", "航天航空", "船舶制造", "军工电子"]),
        theme("512170", "医疗ETF", "医疗", ["医疗服务", "医疗器械"]),
        theme("515210", "钢铁ETF", "钢铁", ["钢铁行业"]),
        theme("159825", "农业ETF", "农业", ["农业", "农牧饲渔", "种植业"]),
        theme("512200", "房地产ETF", "房地产", ["房地产开发", "房地产服务"]),
        theme("516510", "云计算ETF", "云计算", ["云计算", "软件开发", "互联网服务"]),
        theme("159851", "金融科技ETF", "金融科技", ["金融科技", "软件开发", "多元金融"]),
        theme("516970", "基建ETF", "基建", ["基建", "工程建设", "水泥建材"]),
        theme("159611", "电力ETF", "电力", ["电力行业"]),
        theme("515790", "光伏ETF", "光伏", ["光伏"]),
        theme("159766", "旅游ETF", "旅游", ["旅游酒店"]),
        theme("512980", "传媒ETF", "传媒", ["文化传媒", "出版"]),
        theme("159869", "游戏ETF", "游戏", ["游戏"]),
        theme("512690", "酒ETF", "白酒", ["白酒", "酿酒行业"]),
        theme("159928", "消费ETF", "消费", ["消费", "食品饮料", "商业百货", "家用轻工"])
    ]

    private static func item(
        _ code: String,
        _ name: String,
        _ theme: String,
        _ keywords: [String]
    ) -> ETFResearchItem {
        ETFResearchItem(
            code: code,
            name: name,
            theme: theme,
            boardAliases: keywords,
            matchKeywords: keywords,
            isMainlineCandidate: false
        )
    }

    private static func theme(
        _ code: String,
        _ name: String,
        _ theme: String,
        _ aliases: [String]
    ) -> ETFResearchItem {
        ETFResearchItem(
            code: code,
            name: name,
            theme: theme,
            boardAliases: aliases,
            matchKeywords: Array(Set([theme] + aliases)).sorted(),
            isMainlineCandidate: true
        )
    }
}

struct FundNAVPoint: Codable, Sendable {
    let date: String
    let value: Double
}

struct FundPerformanceMetrics: Codable, Sendable {
    let oneMonthReturn: Double?
    let threeMonthReturn: Double?
    let sixMonthReturn: Double?
    let oneYearReturn: Double?
    let annualizedVolatility: Double?
    let maximumDrawdown: Double?
    let sampleCount: Int
    let dataThroughDate: String
}

struct FundComparisonHoldingInput: Sendable {
    let code: String
    let name: String
    let marketValue: Double
    let holdingReturnPercent: Double
    let todayReturnPercent: Double?
    let fundType: String
    let benchmarkName: String
    let officialBenchmark: String
}

struct FundComparisonItem: Codable, Identifiable, Sendable {
    let code: String
    let name: String
    let marketValue: Double
    let positionPercent: Double
    let holdingReturnPercent: Double
    let todayReturnPercent: Double?
    let fundType: String
    let benchmarkName: String
    let performance: FundPerformanceMetrics?

    var id: String { code }
}

struct FundAlternativeAnalysis: Codable, Identifiable, Sendable {
    let sourceFundCode: String
    let sourceFundName: String
    let candidateCode: String
    let candidateName: String
    let candidateTheme: String
    let matchScore: Double
    let matchReason: String
    let coverageNote: String
    let performance: FundPerformanceMetrics?
    let comparisonNotes: [String]

    var id: String { "\(sourceFundCode)-\(candidateCode)" }
}

struct FundComparisonSnapshot: Codable, Sendable {
    let updatedAt: Date
    let items: [FundComparisonItem]
    let alternatives: [FundAlternativeAnalysis]
    let warnings: [String]
}

enum FundPerformanceCalculator {
    static func metrics(points: [FundNAVPoint]) -> FundPerformanceMetrics? {
        let sorted = deduplicated(points)
        guard sorted.count >= 2, let latest = sorted.last else { return nil }
        let latestDate = parseDate(latest.date)
        let recent = Array(sorted.suffix(253))
        let dailyReturns = zip(recent.dropFirst(), recent).compactMap { current, previous -> Double? in
            guard previous.value > 0, current.value > 0 else { return nil }
            return (current.value / previous.value - 1) * 100
        }
        let volatility: Double?
        if dailyReturns.count >= 20 {
            let mean = dailyReturns.reduce(0, +) / Double(dailyReturns.count)
            let variance = dailyReturns.reduce(0) {
                $0 + pow($1 - mean, 2)
            } / Double(dailyReturns.count)
            volatility = sqrt(variance) * sqrt(252)
        } else {
            volatility = nil
        }

        var peak = recent.first?.value ?? latest.value
        var maximumDrawdown = 0.0
        for point in recent where point.value > 0 {
            peak = max(peak, point.value)
            maximumDrawdown = min(maximumDrawdown, (point.value / peak - 1) * 100)
        }
        return FundPerformanceMetrics(
            oneMonthReturn: periodReturn(months: 1, points: sorted, latest: latest, latestDate: latestDate),
            threeMonthReturn: periodReturn(months: 3, points: sorted, latest: latest, latestDate: latestDate),
            sixMonthReturn: periodReturn(months: 6, points: sorted, latest: latest, latestDate: latestDate),
            oneYearReturn: periodReturn(months: 12, points: sorted, latest: latest, latestDate: latestDate),
            annualizedVolatility: volatility,
            maximumDrawdown: recent.count >= 2 ? maximumDrawdown : nil,
            sampleCount: sorted.count,
            dataThroughDate: latest.date
        )
    }

    private static func periodReturn(
        months: Int,
        points: [FundNAVPoint],
        latest: FundNAVPoint,
        latestDate: Date?
    ) -> Double? {
        guard let latestDate,
              let target = Calendar(identifier: .gregorian).date(
                byAdding: .month,
                value: -months,
                to: latestDate
              ),
              let oldestDate = points.first.flatMap({ parseDate($0.date) }),
              oldestDate <= target.addingTimeInterval(10 * 24 * 60 * 60) else {
            return nil
        }
        let base = points.min { first, second in
            abs((parseDate(first.date) ?? .distantPast).timeIntervalSince(target))
                < abs((parseDate(second.date) ?? .distantPast).timeIntervalSince(target))
        }
        guard let base, base.value > 0, latest.value > 0 else { return nil }
        return (latest.value / base.value - 1) * 100
    }

    private static func deduplicated(_ points: [FundNAVPoint]) -> [FundNAVPoint] {
        let valid = points.filter { parseDate($0.date) != nil && $0.value > 0 }
        let byDate = Dictionary(valid.map { ($0.date, $0) }, uniquingKeysWith: { _, latest in latest })
        return byDate.values.sorted { $0.date < $1.date }
    }

    private static func parseDate(_ raw: String) -> Date? {
        dateFormatter.date(from: raw)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

enum FundAlternativeMatcher {
    static func candidates(
        for input: FundComparisonHoldingInput,
        universe: [ETFResearchItem] = ETFResearchUniverse.items,
        limit: Int = 3
    ) -> [(item: ETFResearchItem, score: Double, reason: String, coverage: String)] {
        let searchable = [
            input.name,
            input.fundType,
            input.benchmarkName,
            input.officialBenchmark
        ].joined(separator: " ")
        let composite = input.officialBenchmark.contains("+")
            || input.officialBenchmark.contains("*")
            || input.officialBenchmark.contains("×")
        return universe.compactMap { item in
            let matches = item.matchKeywords.filter {
                searchable.localizedCaseInsensitiveContains($0)
            }
            guard !matches.isEmpty else { return nil }
            let longest = matches.map(\.count).max() ?? 0
            let directTheme = searchable.localizedCaseInsensitiveContains(item.theme)
            let nameMatch = item.matchKeywords.contains {
                input.name.localizedCaseInsensitiveContains($0)
            }
            let score = min(
                100,
                35 + Double(longest * 5) + (directTheme ? 20 : 0) + (nameMatch ? 30 : 0)
            )
            let reason = matches
                .sorted { $0.count > $1.count }
                .prefix(2)
                .joined(separator: "、")
            return (
                item,
                score,
                "基金名称或合同基准匹配“\(reason)”",
                composite ? "仅覆盖复合基准中的部分风格" : "用于同类指数化比较"
            )
        }
        .sorted {
            if $0.score == $1.score { return $0.item.code < $1.item.code }
            return $0.score > $1.score
        }
        .prefix(max(0, limit))
        .map { $0 }
    }

    static func comparisonNotes(
        source: FundPerformanceMetrics?,
        candidate: FundPerformanceMetrics?
    ) -> [String] {
        guard let source, let candidate else {
            return ["历史数据覆盖不足，暂不比较收益与风险"]
        }
        var notes: [String] = []
        if let sourceReturn = source.threeMonthReturn,
           let candidateReturn = candidate.threeMonthReturn {
            let difference = candidateReturn - sourceReturn
            notes.append("近3月收益相差 \(signed(difference)) 个百分点")
        }
        if let sourceDrawdown = source.maximumDrawdown,
           let candidateDrawdown = candidate.maximumDrawdown {
            let difference = abs(candidateDrawdown) - abs(sourceDrawdown)
            notes.append(
                difference <= 0
                    ? "近一年最大回撤少 \(number(abs(difference))) 个百分点"
                    : "近一年最大回撤多 \(number(difference)) 个百分点"
            )
        }
        if let sourceVolatility = source.annualizedVolatility,
           let candidateVolatility = candidate.annualizedVolatility {
            let difference = candidateVolatility - sourceVolatility
            notes.append(
                difference <= 0
                    ? "年化波动低 \(number(abs(difference))) 个百分点"
                    : "年化波动高 \(number(difference)) 个百分点"
            )
        }
        return notes.isEmpty ? ["可比指标覆盖不足"] : notes
    }

    private static func signed(_ value: Double) -> String {
        String(format: "%+.1f", value)
    }

    private static func number(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}

final class FundComparisonService: @unchecked Sendable {
    private struct EastmoneyResponse: Decodable {
        let Datas: [EastmoneyPoint]?
        let TotalCount: Int?
    }

    private struct EastmoneyPoint: Decodable {
        let FSRQ: String?
        let DWJZ: String?
        let LJJZ: String?
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetch(inputs: [FundComparisonHoldingInput]) async -> FundComparisonSnapshot {
        let totalAssets = inputs.reduce(0) { $0 + max(0, $1.marketValue) }
        var fundMetrics: [String: FundPerformanceMetrics] = [:]
        var warnings: [String] = []
        await withTaskGroup(of: (String, FundPerformanceMetrics?).self) { group in
            for input in inputs {
                group.addTask { [session] in
                    let points = try? await Self.fetchFundHistory(code: input.code, session: session)
                    return (input.code, points.flatMap(FundPerformanceCalculator.metrics))
                }
            }
            for await (code, metrics) in group {
                if let metrics {
                    fundMetrics[code] = metrics
                } else {
                    warnings.append("\(code) 历史净值暂不可用")
                }
            }
        }

        let matched = Dictionary(uniqueKeysWithValues: inputs.map {
            ($0.code, FundAlternativeMatcher.candidates(for: $0))
        })
        let candidateCodes = Set(matched.values.flatMap { $0.map(\.item.code) })
        var candidateMetrics: [String: FundPerformanceMetrics] = [:]
        await withTaskGroup(of: (String, FundPerformanceMetrics?).self) { group in
            for code in candidateCodes {
                group.addTask { [session] in
                    let points = try? await Self.fetchETFHistory(code: code, session: session)
                    return (code, points.flatMap(FundPerformanceCalculator.metrics))
                }
            }
            for await (code, metrics) in group {
                if let metrics {
                    candidateMetrics[code] = metrics
                }
            }
        }

        let items = inputs.map { input in
            FundComparisonItem(
                code: input.code,
                name: input.name,
                marketValue: input.marketValue,
                positionPercent: totalAssets > 0 ? input.marketValue / totalAssets * 100 : 0,
                holdingReturnPercent: input.holdingReturnPercent,
                todayReturnPercent: input.todayReturnPercent,
                fundType: input.fundType,
                benchmarkName: input.benchmarkName,
                performance: fundMetrics[input.code]
            )
        }
        .sorted { $0.positionPercent > $1.positionPercent }

        let inputsByCode = Dictionary(uniqueKeysWithValues: inputs.map { ($0.code, $0) })
        let alternatives = matched.flatMap { code, candidates -> [FundAlternativeAnalysis] in
            guard let source = inputsByCode[code] else { return [] }
            return candidates.map { match in
                let metrics = candidateMetrics[match.item.code]
                return FundAlternativeAnalysis(
                    sourceFundCode: source.code,
                    sourceFundName: source.name,
                    candidateCode: match.item.code,
                    candidateName: match.item.name,
                    candidateTheme: match.item.theme,
                    matchScore: match.score,
                    matchReason: match.reason,
                    coverageNote: match.coverage,
                    performance: metrics,
                    comparisonNotes: FundAlternativeMatcher.comparisonNotes(
                        source: fundMetrics[source.code],
                        candidate: metrics
                    )
                )
            }
        }
        .sorted {
            if $0.sourceFundCode == $1.sourceFundCode {
                return $0.matchScore > $1.matchScore
            }
            return $0.sourceFundCode < $1.sourceFundCode
        }
        if alternatives.isEmpty {
            warnings.append("当前持仓暂未匹配到足够明确的指数化替代候选")
        }
        return FundComparisonSnapshot(
            updatedAt: Date(),
            items: items,
            alternatives: alternatives,
            warnings: warnings
        )
    }

    private static func fetchFundHistory(
        code: String,
        session: URLSession
    ) async throws -> [FundNAVPoint] {
        var components = URLComponents(
            string: "https://fundmobapi.eastmoney.com/FundMNewApi/FundMNHisNetList"
        )
        components?.queryItems = [
            URLQueryItem(name: "FCODE", value: code),
            URLQueryItem(name: "pageIndex", value: "1"),
            URLQueryItem(name: "pageSize", value: "400"),
            URLQueryItem(name: "deviceid", value: "FundNotch"),
            URLQueryItem(name: "plat", value: "Iphone"),
            URLQueryItem(name: "product", value: "EFund"),
            URLQueryItem(name: "version", value: "6.2.8")
        ]
        guard let url = components?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        try validate(response)
        let decoded = try JSONDecoder().decode(EastmoneyResponse.self, from: data)
        return (decoded.Datas ?? []).compactMap { item in
            guard let date = item.FSRQ,
                  let value = Double(item.LJJZ ?? "") ?? Double(item.DWJZ ?? ""),
                  value > 0 else { return nil }
            return FundNAVPoint(date: date, value: value)
        }
    }

    private static func fetchETFHistory(
        code: String,
        session: URLSession
    ) async throws -> [FundNAVPoint] {
        let symbol = (code.hasPrefix("5") ? "sh" : "sz") + code
        guard let url = URL(
            string: "https://web.ifzq.gtimg.cn/appstock/app/fqkline/get?param=\(symbol),day,,,400,qfq"
        ) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://gu.qq.com/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        try validate(response)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataNode = root["data"] as? [String: Any],
              let symbolNode = dataNode[symbol] as? [String: Any],
              let rows = (symbolNode["qfqday"] ?? symbolNode["day"]) as? [[Any]] else {
            throw URLError(.cannotParseResponse)
        }
        return rows.compactMap { row in
            guard row.count > 2,
                  let date = row[0] as? String,
                  let value = double(row[2]),
                  value > 0 else { return nil }
            return FundNAVPoint(date: date, value: value)
        }
    }

    private static func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    private static func double(_ value: Any) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? String { return Double(value) }
        return nil
    }
}
