import Foundation

enum BenchmarkAssetClass: String, Codable, CaseIterable, Sendable {
    case domesticLarge
    case domesticMidSmall
    case growthTechnology
    case bonds
    case overseas
    case cash

    var title: String {
        switch self {
        case .domesticLarge: "A股大盘"
        case .domesticMidSmall: "A股中小盘"
        case .growthTechnology: "成长科技"
        case .bonds: "债券"
        case .overseas: "海外权益"
        case .cash: "现金"
        }
    }
}

struct PortfolioBenchmarkComponent: Codable, Identifiable, Sendable {
    let key: String
    let name: String
    let weightPercent: Double
    let assetClass: BenchmarkAssetClass
    let quoteSymbol: String?
    let quoteProxyName: String?
    let source: String

    var id: String { key }
}

struct PortfolioBenchmarkConfiguration: Codable, Sendable {
    let generatedAt: Date
    let components: [PortfolioBenchmarkComponent]
}

struct BenchmarkDailyChange: Codable, Identifiable, Sendable {
    let componentKey: String
    let name: String
    let changePercent: Double
    let weightPercent: Double
    let isProxy: Bool

    var id: String { componentKey }
}

struct StressContribution: Codable, Identifiable, Sendable {
    let assetClass: BenchmarkAssetClass
    let weightPercent: Double
    let shockPercent: Double
    let contributionPercent: Double

    var id: String { assetClass.rawValue }
}

struct PortfolioStressResult: Codable, Identifiable, Sendable {
    let scenarioID: String
    let name: String
    let summary: String
    let portfolioChangePercent: Double
    let estimatedAssetChange: Double
    let contributions: [StressContribution]

    var id: String { scenarioID }
}

struct PortfolioBenchmarkAnalyticsSnapshot: Codable, Sendable {
    let updatedAt: Date
    let configuration: PortfolioBenchmarkConfiguration
    let dailyChanges: [BenchmarkDailyChange]
    let portfolioReturnPercent: Double
    let customBenchmarkReturnPercent: Double
    let broadBenchmarkReturnPercent: Double?
    let customExcessReturnPercent: Double
    let broadExcessReturnPercent: Double?
    let quoteCoveragePercent: Double
    let stressResults: [PortfolioStressResult]
    let warnings: [String]
}

enum PortfolioBenchmarkPlanner {
    static func makeConfiguration(
        holdings: [Holding],
        profiles: [FundBenchmarkProfile],
        generatedAt: Date = Date()
    ) -> PortfolioBenchmarkConfiguration {
        let totalAssets = holdings.reduce(0) { $0 + max(0, $1.marketValue) }
        guard totalAssets > 0 else {
            return PortfolioBenchmarkConfiguration(generatedAt: generatedAt, components: [])
        }
        let profilesByCode = Dictionary(uniqueKeysWithValues: profiles.map { ($0.fundCode, $0) })

        struct Accumulator {
            var name: String
            var weightPercent: Double
            var assetClass: BenchmarkAssetClass
            var quoteSymbol: String?
            var quoteProxyName: String?
            var sources = Set<String>()
        }
        var accumulated: [String: Accumulator] = [:]

        for holding in holdings {
            let holdingWeight = max(0, holding.marketValue) / totalAssets * 100
            let slices = slices(for: profilesByCode[holding.code], fallbackName: holding.name)
            for slice in slices {
                let effectiveWeight = holdingWeight * slice.weight / 100
                var value = accumulated[slice.key] ?? Accumulator(
                    name: slice.name,
                    weightPercent: 0,
                    assetClass: slice.assetClass,
                    quoteSymbol: slice.quoteSymbol,
                    quoteProxyName: slice.quoteProxyName
                )
                value.weightPercent += effectiveWeight
                value.sources.insert(slice.source)
                accumulated[slice.key] = value
            }
        }

        let sum = accumulated.values.reduce(0) { $0 + $1.weightPercent }
        let components = accumulated.map { key, value in
            PortfolioBenchmarkComponent(
                key: key,
                name: value.name,
                weightPercent: sum > 0 ? value.weightPercent / sum * 100 : 0,
                assetClass: value.assetClass,
                quoteSymbol: value.quoteSymbol,
                quoteProxyName: value.quoteProxyName,
                source: value.sources.sorted().joined(separator: "；")
            )
        }.sorted { $0.weightPercent > $1.weightPercent }
        return PortfolioBenchmarkConfiguration(generatedAt: generatedAt, components: components)
    }

    private struct Slice {
        let key: String
        let name: String
        let weight: Double
        let assetClass: BenchmarkAssetClass
        let quoteSymbol: String?
        let quoteProxyName: String?
        let source: String
    }

    private static func slices(for profile: FundBenchmarkProfile?, fallbackName: String) -> [Slice] {
        guard let profile else {
            return [classifiedSlice(text: fallbackName, weight: 100, source: "基金名称推断")]
        }

        if profile.matchSource == .officialBenchmark,
           !profile.officialBenchmark.isEmpty {
            let parts = profile.officialBenchmark
                .replacingOccurrences(of: "＋", with: "+")
                .split(separator: "+")
                .map(String.init)
            let weightedParts = parts.compactMap { part -> (String, Double)? in
                guard let weight = trailingWeight(in: part) else { return nil }
                let name = part
                    .replacingOccurrences(
                        of: #"\*?\s*[0-9]+(?:\.[0-9]+)?\s*%"#,
                        with: "",
                        options: .regularExpression
                    )
                    .replacingOccurrences(of: "收益率", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return (name, weight)
            }
            if !weightedParts.isEmpty {
                let total = weightedParts.reduce(0) { $0 + $1.1 }
                return weightedParts.map {
                    classifiedSlice(
                        text: $0.0,
                        weight: total > 0 ? $0.1 / total * 100 : 0,
                        source: "基金合同基准"
                    )
                }
            }
        }

        return [
            classifiedSlice(
                text: profile.matchedBenchmarkName,
                weight: 100,
                source: profile.matchSource.title
            )
        ]
    }

    private static func trailingWeight(in text: String) -> Double? {
        let pattern = #"[0-9]+(?:\.[0-9]+)?(?=\s*%)"#
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return Double(text[range])
    }

    private static func classifiedSlice(text: String, weight: Double, source: String) -> Slice {
        let compact = text.replacingOccurrences(of: " ", with: "")
        if compact.contains("存款") || compact.contains("现金") || compact.contains("货币") {
            return Slice(
                key: "cash:\(compact)",
                name: text,
                weight: weight,
                assetClass: .cash,
                quoteSymbol: nil,
                quoteProxyName: nil,
                source: source
            )
        }
        if compact.contains("债") {
            return Slice(
                key: "bond:\(compact)",
                name: text,
                weight: weight,
                assetClass: .bonds,
                quoteSymbol: nil,
                quoteProxyName: nil,
                source: source
            )
        }
        if compact.contains("恒生科技") {
            return Slice(
                key: "hstech",
                name: text,
                weight: weight,
                assetClass: .overseas,
                quoteSymbol: "hkHSTECH",
                quoteProxyName: nil,
                source: source
            )
        }
        if compact.contains("恒生") {
            return Slice(
                key: "hsi",
                name: text,
                weight: weight,
                assetClass: .overseas,
                quoteSymbol: "hkHSI",
                quoteProxyName: nil,
                source: source
            )
        }
        if compact.contains("纳斯达克") || compact.contains("纳指") {
            return Slice(
                key: "ndx",
                name: text,
                weight: weight,
                assetClass: .overseas,
                quoteSymbol: "usNDX",
                quoteProxyName: nil,
                source: source
            )
        }
        if compact.contains("标普") {
            return Slice(
                key: "spx",
                name: text,
                weight: weight,
                assetClass: .overseas,
                quoteSymbol: "usINX",
                quoteProxyName: nil,
                source: source
            )
        }
        if compact.contains("中证500") {
            return Slice(
                key: "csi500",
                name: text,
                weight: weight,
                assetClass: .domesticMidSmall,
                quoteSymbol: "sh000905",
                quoteProxyName: nil,
                source: source
            )
        }
        if compact.contains("中证1000") {
            return Slice(
                key: "csi1000",
                name: text,
                weight: weight,
                assetClass: .domesticMidSmall,
                quoteSymbol: "sh000852",
                quoteProxyName: nil,
                source: source
            )
        }
        if compact.contains("创业") {
            return Slice(
                key: "chinext",
                name: text,
                weight: weight,
                assetClass: .growthTechnology,
                quoteSymbol: "sz399006",
                quoteProxyName: nil,
                source: source
            )
        }
        if compact.contains("科创") {
            return Slice(
                key: "star50",
                name: text,
                weight: weight,
                assetClass: .growthTechnology,
                quoteSymbol: "sh000688",
                quoteProxyName: nil,
                source: source
            )
        }
        if ["通信", "电子", "半导体", "科技", "人工智能"].contains(where: compact.contains) {
            return Slice(
                key: "technology-proxy:\(compact)",
                name: text,
                weight: weight,
                assetClass: .growthTechnology,
                quoteSymbol: "sh000688",
                quoteProxyName: "科创50",
                source: source
            )
        }
        return Slice(
            key: compact.contains("沪深300") ? "csi300" : "csi300-proxy:\(compact)",
            name: text.isEmpty ? "沪深300" : text,
            weight: weight,
            assetClass: .domesticLarge,
            quoteSymbol: "sh000300",
            quoteProxyName: compact.contains("沪深300") ? nil : "沪深300",
            source: source
        )
    }
}

enum PortfolioBenchmarkCalculator {
    static func makeSnapshot(
        holdings: [Holding],
        estimatePercents: [String: Double],
        configuration: PortfolioBenchmarkConfiguration,
        marketChanges: [String: Double],
        broadBenchmarkReturn: Double?,
        updatedAt: Date = Date()
    ) -> PortfolioBenchmarkAnalyticsSnapshot {
        let totalAssets = holdings.reduce(0) { $0 + max(0, $1.marketValue) }
        let portfolioReturn = totalAssets > 0
            ? holdings.reduce(0) {
                $0 + max(0, $1.marketValue) * (estimatePercents[$1.code] ?? 0)
            } / totalAssets
            : 0

        var quoteCoverage = 0.0
        var customReturn = 0.0
        var dailyChanges: [BenchmarkDailyChange] = []
        var warnings: [String] = []
        for component in configuration.components {
            if let symbol = component.quoteSymbol,
               let change = marketChanges[symbol] {
                quoteCoverage += component.weightPercent
                customReturn += component.weightPercent * change / 100
                dailyChanges.append(
                    BenchmarkDailyChange(
                        componentKey: component.key,
                        name: component.name,
                        changePercent: change,
                        weightPercent: component.weightPercent,
                        isProxy: component.quoteProxyName != nil
                    )
                )
            } else {
                dailyChanges.append(
                    BenchmarkDailyChange(
                        componentKey: component.key,
                        name: component.name,
                        changePercent: 0,
                        weightPercent: component.weightPercent,
                        isProxy: component.quoteProxyName != nil
                    )
                )
            }
        }
        let missingWeight = max(0, 100 - quoteCoverage)
        if missingWeight > 0.01 {
            warnings.append(
                String(format: "%.1f%% 的债券、现金或不可报价基准当日暂按 0%% 计入", missingWeight)
            )
        }

        return PortfolioBenchmarkAnalyticsSnapshot(
            updatedAt: updatedAt,
            configuration: configuration,
            dailyChanges: dailyChanges.sorted { $0.weightPercent > $1.weightPercent },
            portfolioReturnPercent: portfolioReturn,
            customBenchmarkReturnPercent: customReturn,
            broadBenchmarkReturnPercent: broadBenchmarkReturn,
            customExcessReturnPercent: portfolioReturn - customReturn,
            broadExcessReturnPercent: broadBenchmarkReturn.map { portfolioReturn - $0 },
            quoteCoveragePercent: quoteCoverage,
            stressResults: PortfolioStressTester.evaluate(
                configuration: configuration,
                totalAssets: totalAssets
            ),
            warnings: warnings
        )
    }
}

enum PortfolioStressTester {
    private struct Scenario {
        let id: String
        let name: String
        let summary: String
        let shocks: [BenchmarkAssetClass: Double]
    }

    static func evaluate(
        configuration: PortfolioBenchmarkConfiguration,
        totalAssets: Double
    ) -> [PortfolioStressResult] {
        scenarios.map { scenario in
            let groupedWeights = Dictionary(grouping: configuration.components, by: \.assetClass)
                .mapValues { $0.reduce(0) { $0 + $1.weightPercent } }
            let contributions = BenchmarkAssetClass.allCases.compactMap { assetClass -> StressContribution? in
                let weight = groupedWeights[assetClass] ?? 0
                guard weight > 0 else { return nil }
                let shock = scenario.shocks[assetClass] ?? 0
                return StressContribution(
                    assetClass: assetClass,
                    weightPercent: weight,
                    shockPercent: shock,
                    contributionPercent: weight * shock / 100
                )
            }.sorted { abs($0.contributionPercent) > abs($1.contributionPercent) }
            let change = contributions.reduce(0) { $0 + $1.contributionPercent }
            return PortfolioStressResult(
                scenarioID: scenario.id,
                name: scenario.name,
                summary: scenario.summary,
                portfolioChangePercent: change,
                estimatedAssetChange: totalAssets * change / 100,
                contributions: contributions
            )
        }
    }

    private static let scenarios: [Scenario] = [
        Scenario(
            id: "a-share-correction",
            name: "A股调整",
            summary: "大盘 -5%，中小盘 -7%，成长科技 -10%",
            shocks: [
                .domesticLarge: -5,
                .domesticMidSmall: -7,
                .growthTechnology: -10,
                .bonds: -1,
                .overseas: -4
            ]
        ),
        Scenario(
            id: "liquidity-shock",
            name: "流动性冲击",
            summary: "权益全面快速下跌，债券同步承压",
            shocks: [
                .domesticLarge: -10,
                .domesticMidSmall: -13,
                .growthTechnology: -16,
                .bonds: -3,
                .overseas: -12
            ]
        ),
        Scenario(
            id: "rates-up",
            name: "利率上行",
            summary: "长久期成长与债券估值同时收缩",
            shocks: [
                .domesticLarge: -3,
                .domesticMidSmall: -4,
                .growthTechnology: -8,
                .bonds: -4,
                .overseas: -5
            ]
        ),
        Scenario(
            id: "overseas-risk",
            name: "海外风险",
            summary: "海外权益 -12%，A股受到有限传导",
            shocks: [
                .domesticLarge: -2,
                .domesticMidSmall: -3,
                .growthTechnology: -4,
                .bonds: 0,
                .overseas: -12
            ]
        )
    ]
}

final class PortfolioBenchmarkMarketService: @unchecked Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchChanges(symbols: Set<String>) async throws -> [String: Double] {
        let requested = symbols.union(["sh000300"]).sorted()
        guard !requested.isEmpty,
              let url = URL(string: "https://qt.gtimg.cn/q=\(requested.joined(separator: ","))") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://gu.qq.com/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let payload = String(data: data, encoding: String.Encoding(rawValue: 0x80000632)) ??
                String(data: data, encoding: .isoLatin1) else {
            throw URLError(.badServerResponse)
        }

        var changes: [String: Double] = [:]
        for line in payload.split(separator: ";") {
            guard let equals = line.firstIndex(of: "="),
                  let firstQuote = line.firstIndex(of: "\""),
                  let lastQuote = line.lastIndex(of: "\""),
                  firstQuote < lastQuote else { continue }
            let variable = line[line.startIndex..<equals]
            let symbol = variable.replacingOccurrences(of: "v_", with: "")
            let raw = line[line.index(after: firstQuote)..<lastQuote]
            let fields = raw.split(separator: "~", omittingEmptySubsequences: false)
            guard fields.count > 32, let change = Double(fields[32]) else { continue }
            changes[symbol] = change
        }
        guard !changes.isEmpty else { throw URLError(.cannotParseResponse) }
        return changes
    }
}
