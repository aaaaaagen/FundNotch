import Foundation

struct PortfolioDisciplineConfiguration: Codable, Equatable, Sendable {
    var takeProfitPercent: Double
    var drawdownPercent: Double
    var maximumPositionPercent: Double

    static let `default` = PortfolioDisciplineConfiguration(
        takeProfitPercent: 20,
        drawdownPercent: 5,
        maximumPositionPercent: 35
    )

    var normalized: PortfolioDisciplineConfiguration {
        PortfolioDisciplineConfiguration(
            takeProfitPercent: min(100, max(1, takeProfitPercent)),
            drawdownPercent: min(50, max(1, drawdownPercent)),
            maximumPositionPercent: min(100, max(5, maximumPositionPercent))
        )
    }
}

struct PortfolioDisciplineHolding: Sendable {
    let code: String
    let name: String
    let currentValue: Double
    let costBasis: Double
    let returnPercent: Double
}

struct PortfolioDisciplineState: Codable, Sendable {
    var updatedAt: Date
    var portfolioCostBasis: Double
    var portfolioPeakReturnPercent: Double
    var fundCostBases: [String: Double]
    var fundPeakReturnPercents: [String: Double]
    var activeConditionKeys: Set<String>

    static let empty = PortfolioDisciplineState(
        updatedAt: .distantPast,
        portfolioCostBasis: 0,
        portfolioPeakReturnPercent: 0,
        fundCostBases: [:],
        fundPeakReturnPercents: [:],
        activeConditionKeys: []
    )
}

struct PortfolioDisciplineFundStatus: Identifiable, Sendable {
    let code: String
    let name: String
    let returnPercent: Double
    let peakReturnPercent: Double
    let drawdownPercent: Double
    let positionPercent: Double

    var id: String { code }
}

struct PortfolioDisciplineStatus: Sendable {
    let updatedAt: Date
    let portfolioReturnPercent: Double
    let portfolioPeakReturnPercent: Double
    let portfolioDrawdownPercent: Double
    let funds: [PortfolioDisciplineFundStatus]

    var highestPositionFund: PortfolioDisciplineFundStatus? {
        funds.max { $0.positionPercent < $1.positionPercent }
    }
}

enum PortfolioDisciplineSignalKind: String, Sendable {
    case takeProfit
    case fundDrawdown
    case portfolioDrawdown
    case positionLimit
}

struct PortfolioDisciplineSignal: Sendable {
    let key: String
    let kind: PortfolioDisciplineSignalKind
    let title: String
    let summary: String
    let impact: String
    let condition: String
    let fundCode: String?
    let fundName: String?
    let isImportant: Bool
    let holdingReturnPercent: Double?
    let portfolioReturnPercent: Double
}

struct PortfolioDisciplineEvaluation: Sendable {
    let state: PortfolioDisciplineState
    let status: PortfolioDisciplineStatus
    let signals: [PortfolioDisciplineSignal]
}

enum PortfolioDisciplineEvaluator {
    static func evaluate(
        holdings: [PortfolioDisciplineHolding],
        previousState: PortfolioDisciplineState?,
        configuration: PortfolioDisciplineConfiguration,
        now: Date = Date()
    ) -> PortfolioDisciplineEvaluation {
        let configuration = configuration.normalized
        let usableHoldings = holdings.filter {
            $0.currentValue > 0 && $0.costBasis > 0 && $0.returnPercent.isFinite
        }
        let totalValue = usableHoldings.reduce(0) { $0 + $1.currentValue }
        let totalCost = usableHoldings.reduce(0) { $0 + $1.costBasis }
        let portfolioReturn = totalCost > 0 ? (totalValue / totalCost - 1) * 100 : 0
        let previous = previousState ?? .empty

        let portfolioPeak: Double
        if costBasisChanged(from: previous.portfolioCostBasis, to: totalCost) {
            portfolioPeak = portfolioReturn
        } else {
            portfolioPeak = max(previous.portfolioPeakReturnPercent, portfolioReturn)
        }
        let portfolioDrawdown = drawdown(currentReturn: portfolioReturn, peakReturn: portfolioPeak)

        var fundCostBases: [String: Double] = [:]
        var fundPeaks: [String: Double] = [:]
        var statuses: [PortfolioDisciplineFundStatus] = []
        for holding in usableHoldings {
            let previousCost = previous.fundCostBases[holding.code] ?? 0
            let peak: Double
            if costBasisChanged(from: previousCost, to: holding.costBasis) {
                peak = holding.returnPercent
            } else {
                peak = max(
                    previous.fundPeakReturnPercents[holding.code] ?? holding.returnPercent,
                    holding.returnPercent
                )
            }
            fundCostBases[holding.code] = holding.costBasis
            fundPeaks[holding.code] = peak
            statuses.append(
                PortfolioDisciplineFundStatus(
                    code: holding.code,
                    name: holding.name,
                    returnPercent: holding.returnPercent,
                    peakReturnPercent: peak,
                    drawdownPercent: drawdown(
                        currentReturn: holding.returnPercent,
                        peakReturn: peak
                    ),
                    positionPercent: totalValue > 0 ? holding.currentValue / totalValue * 100 : 0
                )
            )
        }
        statuses.sort { $0.positionPercent > $1.positionPercent }

        var activeKeys = Set<String>()
        var signals: [PortfolioDisciplineSignal] = []

        let portfolioDrawdownKey = thresholdKey(
            prefix: "portfolio-drawdown",
            threshold: configuration.drawdownPercent
        )
        if remainsActive(
            key: portfolioDrawdownKey,
            value: -portfolioDrawdown,
            threshold: configuration.drawdownPercent,
            previous: previous.activeConditionKeys
        ) {
            activeKeys.insert(portfolioDrawdownKey)
            appendIfNew(
                PortfolioDisciplineSignal(
                    key: portfolioDrawdownKey,
                    kind: .portfolioDrawdown,
                    title: "组合回撤达到检查线",
                    summary: "组合持有收益较记录高点回撤 \(percent(abs(portfolioDrawdown)))，达到你设置的 \(percent(configuration.drawdownPercent))。",
                    impact: "当前组合持有收益 \(signedPercent(portfolioReturn))，高点为 \(signedPercent(portfolioPeak))。",
                    condition: "回撤收窄至 \(percent(max(configuration.drawdownPercent - 1, 0))) 以内后解除。",
                    fundCode: nil,
                    fundName: nil,
                    isImportant: true,
                    holdingReturnPercent: nil,
                    portfolioReturnPercent: portfolioReturn
                ),
                previous: previous.activeConditionKeys,
                signals: &signals
            )
        }

        for status in statuses {
            let takeProfitKey = thresholdKey(
                prefix: "take-profit-\(status.code)",
                threshold: configuration.takeProfitPercent
            )
            if remainsActive(
                key: takeProfitKey,
                value: status.returnPercent,
                threshold: configuration.takeProfitPercent,
                previous: previous.activeConditionKeys
            ) {
                activeKeys.insert(takeProfitKey)
                appendIfNew(
                    PortfolioDisciplineSignal(
                        key: takeProfitKey,
                        kind: .takeProfit,
                        title: "\(shortName(status.name))达到止盈检查线",
                        summary: "当前持有收益 \(signedPercent(status.returnPercent))，达到你设置的 \(percent(configuration.takeProfitPercent))。",
                        impact: "当前仓位占组合 \(percent(status.positionPercent))，这是复核计划的提醒，不会自动卖出。",
                        condition: "持有收益回落至 \(percent(max(configuration.takeProfitPercent - 1, 0))) 以下后解除。",
                        fundCode: status.code,
                        fundName: status.name,
                        isImportant: false,
                        holdingReturnPercent: status.returnPercent,
                        portfolioReturnPercent: portfolioReturn
                    ),
                    previous: previous.activeConditionKeys,
                    signals: &signals
                )
            }

            let drawdownKey = thresholdKey(
                prefix: "fund-drawdown-\(status.code)",
                threshold: configuration.drawdownPercent
            )
            if remainsActive(
                key: drawdownKey,
                value: -status.drawdownPercent,
                threshold: configuration.drawdownPercent,
                previous: previous.activeConditionKeys
            ) {
                activeKeys.insert(drawdownKey)
                appendIfNew(
                    PortfolioDisciplineSignal(
                        key: drawdownKey,
                        kind: .fundDrawdown,
                        title: "\(shortName(status.name))回撤达到检查线",
                        summary: "持有收益较记录高点回撤 \(percent(abs(status.drawdownPercent)))，达到你设置的 \(percent(configuration.drawdownPercent))。",
                        impact: "当前持有收益 \(signedPercent(status.returnPercent))，记录高点为 \(signedPercent(status.peakReturnPercent))。",
                        condition: "回撤收窄至 \(percent(max(configuration.drawdownPercent - 1, 0))) 以内后解除。",
                        fundCode: status.code,
                        fundName: status.name,
                        isImportant: true,
                        holdingReturnPercent: status.returnPercent,
                        portfolioReturnPercent: portfolioReturn
                    ),
                    previous: previous.activeConditionKeys,
                    signals: &signals
                )
            }

            let positionKey = thresholdKey(
                prefix: "position-\(status.code)",
                threshold: configuration.maximumPositionPercent
            )
            if remainsActive(
                key: positionKey,
                value: status.positionPercent,
                threshold: configuration.maximumPositionPercent,
                previous: previous.activeConditionKeys
            ) {
                activeKeys.insert(positionKey)
                appendIfNew(
                    PortfolioDisciplineSignal(
                        key: positionKey,
                        kind: .positionLimit,
                        title: "\(shortName(status.name))仓位超过上限",
                        summary: "当前占组合 \(percent(status.positionPercent))，超过你设置的 \(percent(configuration.maximumPositionPercent)) 上限。",
                        impact: "单只基金集中度较高时，组合更容易被其波动主导。",
                        condition: "仓位降至 \(percent(max(configuration.maximumPositionPercent - 1, 0))) 以下后解除。",
                        fundCode: status.code,
                        fundName: status.name,
                        isImportant: true,
                        holdingReturnPercent: status.returnPercent,
                        portfolioReturnPercent: portfolioReturn
                    ),
                    previous: previous.activeConditionKeys,
                    signals: &signals
                )
            }
        }

        let state = PortfolioDisciplineState(
            updatedAt: now,
            portfolioCostBasis: totalCost,
            portfolioPeakReturnPercent: portfolioPeak,
            fundCostBases: fundCostBases,
            fundPeakReturnPercents: fundPeaks,
            activeConditionKeys: activeKeys
        )
        let status = PortfolioDisciplineStatus(
            updatedAt: now,
            portfolioReturnPercent: portfolioReturn,
            portfolioPeakReturnPercent: portfolioPeak,
            portfolioDrawdownPercent: portfolioDrawdown,
            funds: statuses
        )
        return PortfolioDisciplineEvaluation(state: state, status: status, signals: signals)
    }

    private static func costBasisChanged(from previous: Double, to current: Double) -> Bool {
        guard previous > 0, current > 0 else { return true }
        return abs(current - previous) / previous > 0.01
    }

    private static func drawdown(currentReturn: Double, peakReturn: Double) -> Double {
        let currentFactor = 1 + currentReturn / 100
        let peakFactor = 1 + peakReturn / 100
        guard currentFactor > 0, peakFactor > 0 else { return 0 }
        return (currentFactor / peakFactor - 1) * 100
    }

    private static func remainsActive(
        key: String,
        value: Double,
        threshold: Double,
        previous: Set<String>
    ) -> Bool {
        if value >= threshold { return true }
        return previous.contains(key) && value >= max(0, threshold - 1)
    }

    private static func appendIfNew(
        _ signal: PortfolioDisciplineSignal,
        previous: Set<String>,
        signals: inout [PortfolioDisciplineSignal]
    ) {
        guard !previous.contains(signal.key) else { return }
        signals.append(signal)
    }

    private static func thresholdKey(prefix: String, threshold: Double) -> String {
        "\(prefix)-\(String(format: "%.2f", threshold))"
    }

    private static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }

    private static func signedPercent(_ value: Double) -> String {
        String(format: "%+.1f%%", value)
    }

    private static func shortName(_ name: String) -> String {
        name
            .replacingOccurrences(of: "证券投资基金", with: "")
            .replacingOccurrences(of: "混合型", with: "")
            .replacingOccurrences(of: "指数型", with: "")
    }
}
