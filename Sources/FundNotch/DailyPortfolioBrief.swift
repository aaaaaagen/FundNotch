import Foundation

enum DailyPortfolioBriefStatus: String, Codable, Sendable {
    case intradayEstimate
    case official
    case snapshot

    var title: String {
        switch self {
        case .intradayEstimate: "盘中估算"
        case .official: "官方收盘"
        case .snapshot: "休市快照"
        }
    }
}

struct DailyBriefFundInput: Sendable {
    let code: String
    let name: String
    let marketValue: Double
    let todayReturnPercent: Double?
    let isCurrentDay: Bool
}

struct DailyBriefContribution: Codable, Identifiable, Sendable {
    let code: String
    let name: String
    let returnPercent: Double
    let amount: Double

    var id: String { code }
}

struct DailyPortfolioBriefInput: Sendable {
    let date: String
    let generatedAt: Date
    let status: DailyPortfolioBriefStatus
    let totalAssets: Double
    let funds: [DailyBriefFundInput]
    let customBenchmarkReturn: Double?
    let broadBenchmarkReturn: Double?
    let customExcessReturn: Double?
    let broadExcessReturn: Double?
    let benchmarkCoveragePercent: Double?
    let shanghaiIndexReturn: Double?
    let marketNetInflow: Double?
    let portfolioDrawdownPercent: Double?
    let highestPositionPercent: Double?
    let highestPositionName: String?
    let maximumOverlapPercent: Double?
    let maximumOverlapNames: String?
    let worstStressName: String?
    let worstStressLoss: Double?
    let dataWarnings: [String]
}

struct DailyPortfolioBrief: Codable, Identifiable, Sendable {
    let date: String
    let generatedAt: Date
    let status: DailyPortfolioBriefStatus
    let totalAssets: Double
    let todayProfit: Double
    let portfolioReturnPercent: Double
    let upCount: Int
    let downCount: Int
    let flatCount: Int
    let customBenchmarkReturn: Double?
    let broadBenchmarkReturn: Double?
    let customExcessReturn: Double?
    let broadExcessReturn: Double?
    let shanghaiIndexReturn: Double?
    let marketNetInflow: Double?
    let topContributors: [DailyBriefContribution]
    let bottomContributors: [DailyBriefContribution]
    let headline: String
    let observations: [String]
    let riskNotes: [String]
    let sourceNotes: [String]

    var id: String { date }
}

enum DailyPortfolioBriefBuilder {
    static func make(input: DailyPortfolioBriefInput) -> DailyPortfolioBrief {
        let totalInvested = input.funds.reduce(0) { $0 + max(0, $1.marketValue) }
        let contributions = input.funds.compactMap { fund -> DailyBriefContribution? in
            guard let change = fund.todayReturnPercent, fund.isCurrentDay else { return nil }
            return DailyBriefContribution(
                code: fund.code,
                name: fund.name,
                returnPercent: change,
                amount: fund.marketValue * change / 100
            )
        }
        let todayProfit = contributions.reduce(0) { $0 + $1.amount }
        let portfolioReturn = totalInvested > 0 ? todayProfit / totalInvested * 100 : 0
        let sorted = contributions.sorted { $0.amount > $1.amount }
        let positives = Array(sorted.filter { $0.amount > 0 }.prefix(3))
        let negatives = Array(sorted.reversed().filter { $0.amount < 0 }.prefix(3))
        let upCount = contributions.filter { $0.returnPercent > 0.005 }.count
        let downCount = contributions.filter { $0.returnPercent < -0.005 }.count
        let flatCount = max(0, contributions.count - upCount - downCount)

        var observations: [String] = []
        if let customExcess = input.customExcessReturn {
            observations.append(
                "相对组合定制基准\(customExcess >= 0 ? "领先" : "落后") \(percent(abs(customExcess)))"
            )
        }
        if let broadExcess = input.broadExcessReturn {
            observations.append(
                "相对沪深300\(broadExcess >= 0 ? "领先" : "落后") \(percent(abs(broadExcess)))"
            )
        }
        if let top = positives.first {
            observations.append(
                "\(shortName(top.name))贡献最多，影响 \(signedMoney(top.amount))"
            )
        }
        if let bottom = negatives.first {
            observations.append(
                "\(shortName(bottom.name))拖累最多，影响 \(signedMoney(bottom.amount))"
            )
        }
        if let marketFlow = input.marketNetInflow {
            observations.append(
                "沪深A股资金净流入估算 \(signedYi(marketFlow))"
            )
        }

        var risks: [String] = []
        if contributions.count < input.funds.count {
            risks.append("仅 \(contributions.count)/\(input.funds.count) 只基金具有当日可用数据")
        }
        if let coverage = input.benchmarkCoveragePercent, coverage < 80 {
            risks.append("组合基准行情覆盖 \(percent(coverage))，超额收益需结合缺失成分理解")
        }
        if let drawdown = input.portfolioDrawdownPercent, drawdown <= -5 {
            risks.append("组合持有收益较高点回撤 \(percent(abs(drawdown)))")
        }
        if let position = input.highestPositionPercent,
           let name = input.highestPositionName,
           position >= 35 {
            risks.append("\(shortName(name))占组合 \(percent(position))，单只仓位较集中")
        }
        if let overlap = input.maximumOverlapPercent,
           let names = input.maximumOverlapNames,
           overlap >= 30 {
            risks.append("\(names)披露重仓重合 \(percent(overlap))")
        }
        if let stressName = input.worstStressName,
           let loss = input.worstStressLoss,
           loss < 0 {
            risks.append("\(stressName)压力情景估算影响 \(signedMoney(loss))")
        }

        let headline: String
        if contributions.isEmpty {
            headline = "今日数据尚未形成完整组合结论"
        } else if abs(portfolioReturn) < 0.05 {
            headline = "组合今日整体接近平盘"
        } else {
            headline = "组合今日\(portfolioReturn >= 0 ? "上涨" : "下跌") \(percent(abs(portfolioReturn)))"
        }
        var sources = [
            "\(input.status.title) · \(contributions.count)/\(input.funds.count) 只基金纳入",
            "收益按导入持仓金额加权"
        ]
        sources.append(contentsOf: input.dataWarnings)
        return DailyPortfolioBrief(
            date: input.date,
            generatedAt: input.generatedAt,
            status: input.status,
            totalAssets: input.totalAssets,
            todayProfit: todayProfit,
            portfolioReturnPercent: portfolioReturn,
            upCount: upCount,
            downCount: downCount,
            flatCount: flatCount,
            customBenchmarkReturn: input.customBenchmarkReturn,
            broadBenchmarkReturn: input.broadBenchmarkReturn,
            customExcessReturn: input.customExcessReturn,
            broadExcessReturn: input.broadExcessReturn,
            shanghaiIndexReturn: input.shanghaiIndexReturn,
            marketNetInflow: input.marketNetInflow,
            topContributors: positives,
            bottomContributors: negatives,
            headline: headline,
            observations: Array(observations.prefix(5)),
            riskNotes: Array(risks.prefix(5)),
            sourceNotes: Array(Set(sources)).sorted()
        )
    }

    private static func percent(_ value: Double) -> String {
        String(format: "%.2f%%", value)
    }

    private static func signedMoney(_ value: Double) -> String {
        String(format: "%@¥%.2f", value >= 0 ? "+" : "-", abs(value))
    }

    private static func signedYi(_ value: Double) -> String {
        String(format: "%@%.2f亿", value >= 0 ? "+" : "-", abs(value) / 100_000_000)
    }

    private static func shortName(_ name: String) -> String {
        let clean = name
            .replacingOccurrences(of: "证券投资基金", with: "")
            .replacingOccurrences(of: "混合型", with: "")
            .replacingOccurrences(of: "指数型", with: "")
        return clean.count > 12 ? "\(clean.prefix(12))…" : clean
    }
}
