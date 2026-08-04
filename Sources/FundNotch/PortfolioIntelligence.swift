import Foundation

enum BenchmarkMatchSource: String, Codable, Sendable {
    case officialIndex
    case officialBenchmark
    case inferred
    case fallback

    var title: String {
        switch self {
        case .officialIndex: "官方指数"
        case .officialBenchmark: "官方基准"
        case .inferred: "类型推断"
        case .fallback: "通用参考"
        }
    }
}

struct FundBenchmarkProfile: Codable, Identifiable, Sendable {
    let fundCode: String
    let fundName: String
    let fundType: String
    let officialBenchmark: String
    let indexCode: String?
    let indexName: String?
    let matchedBenchmarkCode: String?
    let matchedBenchmarkName: String
    let matchSource: BenchmarkMatchSource

    var id: String { fundCode }
}

struct DisclosedFundStock: Codable, Sendable {
    let code: String
    let name: String
    let weightPercent: Double
    let industryCode: String?
    let industryName: String?
}

struct FundDisclosure: Codable, Sendable {
    let fundCode: String
    let disclosureDate: String?
    let stocks: [DisclosedFundStock]
}

struct PortfolioStockExposure: Codable, Identifiable, Sendable {
    let code: String
    let name: String
    let amount: Double
    let portfolioPercent: Double
    let fundCount: Int
    let fundNames: [String]

    var id: String { code }
}

struct PortfolioIndustryExposure: Codable, Identifiable, Sendable {
    let name: String
    let amount: Double
    let portfolioPercent: Double
    let fundCount: Int

    var id: String { name }
}

struct FundOverlap: Codable, Identifiable, Sendable {
    let firstFundCode: String
    let firstFundName: String
    let secondFundCode: String
    let secondFundName: String
    let overlapPercent: Double
    let commonStockCount: Int

    var id: String { "\(firstFundCode)-\(secondFundCode)" }
}

struct PortfolioIntelligenceSnapshot: Codable, Sendable {
    let updatedAt: Date
    let disclosureDates: [String]
    let benchmarkProfiles: [FundBenchmarkProfile]
    let stockExposures: [PortfolioStockExposure]
    let industryExposures: [PortfolioIndustryExposure]
    let overlaps: [FundOverlap]
    let disclosedCoveragePercent: Double
    let warnings: [String]
}

enum BenchmarkResolver {
    static func resolve(
        fundCode: String,
        fundName: String,
        fundType: String,
        officialBenchmark: String,
        indexCode: String?,
        indexName: String?
    ) -> FundBenchmarkProfile {
        let cleanIndexName = meaningful(indexName)
        let cleanIndexCode = meaningful(indexCode)
        if let cleanIndexName, !cleanIndexName.isEmpty {
            return FundBenchmarkProfile(
                fundCode: fundCode,
                fundName: fundName,
                fundType: fundType,
                officialBenchmark: officialBenchmark,
                indexCode: cleanIndexCode,
                indexName: cleanIndexName,
                matchedBenchmarkCode: cleanIndexCode,
                matchedBenchmarkName: cleanIndexName,
                matchSource: .officialIndex
            )
        }

        let cleanOfficialBenchmark = meaningful(officialBenchmark)
        if let cleanOfficialBenchmark {
            return FundBenchmarkProfile(
                fundCode: fundCode,
                fundName: fundName,
                fundType: fundType,
                officialBenchmark: cleanOfficialBenchmark,
                indexCode: cleanIndexCode,
                indexName: cleanIndexName,
                matchedBenchmarkCode: nil,
                matchedBenchmarkName: cleanOfficialBenchmark,
                matchSource: .officialBenchmark
            )
        }

        let searchable = "\(fundType) \(fundName)"
        if let match = commonBenchmarks.first(where: { item in
            item.keywords.contains { searchable.localizedCaseInsensitiveContains($0) }
        }) {
            return FundBenchmarkProfile(
                fundCode: fundCode,
                fundName: fundName,
                fundType: fundType,
                officialBenchmark: "",
                indexCode: cleanIndexCode,
                indexName: cleanIndexName,
                matchedBenchmarkCode: match.code,
                matchedBenchmarkName: match.name,
                matchSource: .inferred
            )
        }

        let fallback: (String?, String)
        if fundType.contains("债") {
            fallback = (nil, "中债综合指数")
        } else if fundType.contains("货币") {
            fallback = (nil, "银行活期存款利率")
        } else {
            fallback = ("000300", "沪深300")
        }
        return FundBenchmarkProfile(
            fundCode: fundCode,
            fundName: fundName,
            fundType: fundType,
            officialBenchmark: "",
            indexCode: cleanIndexCode,
            indexName: cleanIndexName,
            matchedBenchmarkCode: fallback.0,
            matchedBenchmarkName: fallback.1,
            matchSource: .fallback
        )
    }

    private static func meaningful(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty,
              value != "--",
              value != "-" else { return nil }
        return value
    }

    private static let commonBenchmarks: [(keywords: [String], code: String?, name: String)] = [
        (["中证全指通信设备"], "931160", "中证全指通信设备指数"),
        (["科创50", "科创板50"], "000688", "科创50"),
        (["创业板"], "399006", "创业板指"),
        (["中证1000"], "000852", "中证1000"),
        (["中证500"], "000905", "中证500"),
        (["沪深300"], "000300", "沪深300"),
        (["上证50"], "000016", "上证50"),
        (["上证指数", "上证综指"], "000001", "上证指数"),
        (["恒生科技"], nil, "恒生科技指数"),
        (["恒生指数"], nil, "恒生指数"),
        (["纳斯达克100", "纳指100"], nil, "纳斯达克100"),
        (["标普500"], nil, "标普500")
    ]
}

enum PortfolioIntelligenceAnalyzer {
    static func makeSnapshot(
        holdings: [Holding],
        disclosures: [FundDisclosure],
        profiles: [FundBenchmarkProfile],
        warnings: [String] = [],
        updatedAt: Date = Date()
    ) -> PortfolioIntelligenceSnapshot {
        let totalAssets = holdings.reduce(0) { $0 + max(0, $1.marketValue) }
        let holdingsByCode = Dictionary(uniqueKeysWithValues: holdings.map { ($0.code, $0) })
        let disclosuresByCode = Dictionary(uniqueKeysWithValues: disclosures.map { ($0.fundCode, $0) })

        struct StockAccumulator {
            var name: String
            var amount = 0.0
            var fundNames = Set<String>()
        }
        struct IndustryAccumulator {
            var amount = 0.0
            var fundCodes = Set<String>()
        }

        var stocks: [String: StockAccumulator] = [:]
        var industries: [String: IndustryAccumulator] = [:]
        for disclosure in disclosures {
            guard let holding = holdingsByCode[disclosure.fundCode] else { continue }
            for stock in disclosure.stocks where stock.weightPercent > 0 {
                let amount = max(0, holding.marketValue) * stock.weightPercent / 100
                var stockAccumulator = stocks[stock.code] ?? StockAccumulator(name: stock.name)
                stockAccumulator.name = stock.name
                stockAccumulator.amount += amount
                stockAccumulator.fundNames.insert(holding.name)
                stocks[stock.code] = stockAccumulator

                if let industry = stock.industryName?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !industry.isEmpty {
                    var industryAccumulator = industries[industry] ?? IndustryAccumulator()
                    industryAccumulator.amount += amount
                    industryAccumulator.fundCodes.insert(disclosure.fundCode)
                    industries[industry] = industryAccumulator
                }
            }
        }

        let stockExposures = stocks.map { code, value in
            PortfolioStockExposure(
                code: code,
                name: value.name,
                amount: value.amount,
                portfolioPercent: totalAssets > 0 ? value.amount / totalAssets * 100 : 0,
                fundCount: value.fundNames.count,
                fundNames: value.fundNames.sorted()
            )
        }.sorted { $0.amount > $1.amount }

        let industryExposures = industries.map { name, value in
            PortfolioIndustryExposure(
                name: name,
                amount: value.amount,
                portfolioPercent: totalAssets > 0 ? value.amount / totalAssets * 100 : 0,
                fundCount: value.fundCodes.count
            )
        }.sorted { $0.amount > $1.amount }

        var overlaps: [FundOverlap] = []
        for firstIndex in holdings.indices {
            for secondIndex in holdings.indices where secondIndex > firstIndex {
                let first = holdings[firstIndex]
                let second = holdings[secondIndex]
                guard let firstDisclosure = disclosuresByCode[first.code],
                      let secondDisclosure = disclosuresByCode[second.code] else { continue }
                let firstWeights = Dictionary(
                    uniqueKeysWithValues: firstDisclosure.stocks.map { ($0.code, $0.weightPercent) }
                )
                let secondWeights = Dictionary(
                    uniqueKeysWithValues: secondDisclosure.stocks.map { ($0.code, $0.weightPercent) }
                )
                let commonCodes = Set(firstWeights.keys).intersection(secondWeights.keys)
                let overlap = commonCodes.reduce(0) {
                    $0 + min(firstWeights[$1] ?? 0, secondWeights[$1] ?? 0)
                }
                overlaps.append(
                    FundOverlap(
                        firstFundCode: first.code,
                        firstFundName: first.name,
                        secondFundCode: second.code,
                        secondFundName: second.name,
                        overlapPercent: overlap,
                        commonStockCount: commonCodes.count
                    )
                )
            }
        }
        overlaps.sort { $0.overlapPercent > $1.overlapPercent }

        let disclosedAmount = stockExposures.reduce(0) { $0 + $1.amount }
        let dates = Set(disclosures.compactMap(\.disclosureDate)).sorted(by: >)
        return PortfolioIntelligenceSnapshot(
            updatedAt: updatedAt,
            disclosureDates: dates,
            benchmarkProfiles: profiles.sorted { $0.fundCode < $1.fundCode },
            stockExposures: stockExposures,
            industryExposures: industryExposures,
            overlaps: overlaps,
            disclosedCoveragePercent: totalAssets > 0 ? disclosedAmount / totalAssets * 100 : 0,
            warnings: warnings
        )
    }
}

final class PortfolioIntelligenceService: @unchecked Sendable {
    private struct DetailResponse: Decodable {
        let Datas: DetailData
    }

    private struct DetailData: Decodable {
        let SHORTNAME: String?
        let FTYPE: String?
        let BENCH: String?
        let PERFCMP: String?
        let INDEXCODE: String?
        let INDEXNAME: String?
    }

    private struct PositionResponse: Decodable {
        let Datas: PositionData
        let Expansion: String?
    }

    private struct PositionData: Decodable {
        let fundStocks: [PositionStock]?
    }

    private struct PositionStock: Decodable {
        let GPDM: String?
        let GPJC: String?
        let JZBL: String?
        let INDEXCODE: String?
        let INDEXNAME: String?
    }

    private struct FundResult: Sendable {
        let profile: FundBenchmarkProfile?
        let disclosure: FundDisclosure?
        let warning: String?
    }

    func fetch(holdings: [Holding]) async -> PortfolioIntelligenceSnapshot {
        let results = await withTaskGroup(of: FundResult.self) { group in
            for holding in holdings {
                group.addTask { [weak self] in
                    guard let self else {
                        return FundResult(profile: nil, disclosure: nil, warning: "\(holding.name) 数据服务已释放")
                    }
                    return await self.fetchFund(holding)
                }
            }
            var collected: [FundResult] = []
            for await result in group {
                collected.append(result)
            }
            return collected
        }
        return PortfolioIntelligenceAnalyzer.makeSnapshot(
            holdings: holdings,
            disclosures: results.compactMap(\.disclosure),
            profiles: results.compactMap(\.profile),
            warnings: results.compactMap(\.warning)
        )
    }

    private func fetchFund(_ holding: Holding) async -> FundResult {
        do {
            async let detail: DetailData = fetchDetail(code: holding.code)
            async let position: (PositionData, String?) = fetchPositions(code: holding.code)
            let (detailValue, positionValue) = try await (detail, position)
            let benchmark = detailValue.BENCH?.apiValue ?? detailValue.PERFCMP?.apiValue ?? ""
            let profile = BenchmarkResolver.resolve(
                fundCode: holding.code,
                fundName: detailValue.SHORTNAME?.apiValue ?? holding.name,
                fundType: detailValue.FTYPE?.apiValue ?? "未分类",
                officialBenchmark: benchmark,
                indexCode: detailValue.INDEXCODE?.apiValue,
                indexName: detailValue.INDEXNAME?.apiValue
            )
            let stocks = (positionValue.0.fundStocks ?? []).compactMap { item -> DisclosedFundStock? in
                guard let code = item.GPDM?.apiValue,
                      let name = item.GPJC?.apiValue,
                      let weight = Double(item.JZBL ?? "") else { return nil }
                return DisclosedFundStock(
                    code: code,
                    name: name,
                    weightPercent: weight,
                    industryCode: item.INDEXCODE?.apiValue,
                    industryName: item.INDEXNAME?.apiValue
                )
            }
            return FundResult(
                profile: profile,
                disclosure: FundDisclosure(
                    fundCode: holding.code,
                    disclosureDate: positionValue.1?.apiValue,
                    stocks: stocks
                ),
                warning: stocks.isEmpty ? "\(holding.name) 暂无可用披露持仓" : nil
            )
        } catch {
            let fallback = BenchmarkResolver.resolve(
                fundCode: holding.code,
                fundName: holding.name,
                fundType: "未分类",
                officialBenchmark: "",
                indexCode: nil,
                indexName: nil
            )
            return FundResult(
                profile: fallback,
                disclosure: nil,
                warning: "\(holding.name) 穿透数据获取失败"
            )
        }
    }

    private func fetchDetail(code: String) async throws -> DetailData {
        let url = try endpoint(
            path: "FundMNDetailInformation",
            code: code
        )
        let (data, response) = try await URLSession.shared.data(from: url)
        try validate(response)
        return try JSONDecoder().decode(DetailResponse.self, from: data).Datas
    }

    private func fetchPositions(code: String) async throws -> (PositionData, String?) {
        let url = try endpoint(
            path: "FundMNInverstPosition",
            code: code
        )
        let (data, response) = try await URLSession.shared.data(from: url)
        try validate(response)
        let decoded = try JSONDecoder().decode(PositionResponse.self, from: data)
        return (decoded.Datas, decoded.Expansion)
    }

    private func endpoint(path: String, code: String) throws -> URL {
        var components = URLComponents(
            string: "https://fundmobapi.eastmoney.com/FundMNewApi/\(path)"
        )
        components?.queryItems = [
            URLQueryItem(name: "FCODE", value: code),
            URLQueryItem(name: "deviceid", value: "FundNotch"),
            URLQueryItem(name: "plat", value: "Iphone"),
            URLQueryItem(name: "product", value: "EFund"),
            URLQueryItem(name: "version", value: "6.2.8")
        ]
        guard let url = components?.url else { throw URLError(.badURL) }
        return url
    }

    private func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }
}

private extension String {
    var apiValue: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || value == "--" || value == "-" ? nil : value
    }
}
