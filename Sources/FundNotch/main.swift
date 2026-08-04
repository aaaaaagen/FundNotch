import AppKit
import Foundation
import ImageIO
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import Vision

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map { start in
            Array(self[start..<Swift.min(start + size, count)])
        }
    }
}

struct Holding: Codable, Identifiable, Sendable {
    var id: String { code }
    let code: String
    let name: String
    let marketValue: Double
    let holdingProfit: Double
    let shares: Double?
    let costAmount: Double?

    init(
        code: String,
        name: String,
        marketValue: Double,
        holdingProfit: Double,
        shares: Double? = nil,
        costAmount: Double? = nil
    ) {
        self.code = code
        self.name = name
        self.marketValue = marketValue
        self.holdingProfit = holdingProfit
        self.shares = shares
        self.costAmount = costAmount
    }
}

struct PortfolioSnapshot: Codable, Sendable {
    let accountAsset: Double?
    let accountAssetIncludesTodayProfit: Bool?
    let capturedAt: Date?
    let holdings: [Holding]
}

struct PortfolioHistoryPoint: Codable, Identifiable, Sendable {
    let capturedAt: Date
    let totalAssets: Double
    let todayProfit: Double
    let holdingProfit: Double
    let fundEstimatePercents: [String: Double]

    var id: Date { capturedAt }
}

enum FundDataSource: String, Codable, Sendable {
    case official
    case estimate
    case modeled
}

enum EstimateFreshness: Sendable {
    case fresh
    case stale
    case missing
}

struct FundEstimate: Codable, Sendable {
    let fundcode: String
    let name: String
    let gsz: String
    let gszzl: String
    let gztime: String
    let source: FundDataSource?
    let holdingsCoverage: Double?
    let quotedHoldings: Int?
    let disclosedHoldings: Int?
    let rawEstimatePercent: Double?
    let calibrationAdjustment: Double?
    let calibrationSamples: Int?
    let drivers: [FundDriver]?

    init(
        fundcode: String,
        name: String,
        gsz: String,
        gszzl: String,
        gztime: String,
        source: FundDataSource,
        holdingsCoverage: Double? = nil,
        quotedHoldings: Int? = nil,
        disclosedHoldings: Int? = nil,
        rawEstimatePercent: Double? = nil,
        calibrationAdjustment: Double? = nil,
        calibrationSamples: Int? = nil,
        drivers: [FundDriver]? = nil
    ) {
        self.fundcode = fundcode
        self.name = name
        self.gsz = gsz
        self.gszzl = gszzl
        self.gztime = gztime
        self.source = source
        self.holdingsCoverage = holdingsCoverage
        self.quotedHoldings = quotedHoldings
        self.disclosedHoldings = disclosedHoldings
        self.rawEstimatePercent = rawEstimatePercent
        self.calibrationAdjustment = calibrationAdjustment
        self.calibrationSamples = calibrationSamples
        self.drivers = drivers
    }

    var estimatePercent: Double {
        Double(gszzl) ?? 0
    }

    var dataSource: FundDataSource {
        source ?? .estimate
    }

    var isCurrentDay: Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        return gztime.hasPrefix(formatter.string(from: Date()))
    }
}

struct FundDriver: Codable, Identifiable, Sendable {
    let name: String
    let symbol: String
    let weight: Double
    let changePercent: Double
    let contributionPercent: Double

    var id: String { symbol }
}

struct EstimateAccuracySample: Codable, Identifiable, Sendable {
    let date: String
    let modeledPercent: Double
    let actualPercent: Double
    let error: Double

    var id: String { date }
}

struct EstimateAccuracyReport: Sendable {
    let samples: [EstimateAccuracySample]

    var sampleCount: Int { samples.count }
    var meanAbsoluteError: Double {
        guard !samples.isEmpty else { return 0 }
        return samples.reduce(0) { $0 + abs($1.error) } / Double(samples.count)
    }
    var maximumAbsoluteError: Double {
        samples.map { abs($0.error) }.max() ?? 0
    }
    var directionHitRate: Double {
        guard !samples.isEmpty else { return 0 }
        let hits = samples.filter { sample in
            if abs(sample.modeledPercent) < 0.005, abs(sample.actualPercent) < 0.005 {
                return true
            }
            return sample.modeledPercent * sample.actualPercent > 0
        }.count
        return Double(hits) / Double(samples.count) * 100
    }
}

struct DailyFundReview: Codable, Identifiable, Sendable {
    let code: String
    let name: String
    let marketValue: Double
    let modeledPercent: Double?
    let actualPercent: Double
    let modeledProfit: Double?
    let actualProfit: Double

    var id: String { code }
}

struct DailyReview: Codable, Identifiable, Sendable {
    let date: String
    let finalizedAt: Date
    let totalAssets: Double
    let modeledProfit: Double?
    let actualProfit: Double
    let meanAbsoluteError: Double?
    let directionHitRate: Double?
    let upCount: Int
    let downCount: Int
    let dominantFundCode: String
    let dominantFundName: String
    let dominantFundProfit: Double
    let dominantDriverName: String?
    let dominantDriverFundName: String?
    let dominantDriverChangePercent: Double?
    let dominantDriverImpact: Double?
    let funds: [DailyFundReview]

    var id: String { date }
}

private struct DailyReviewDraft: Codable, Sendable {
    let date: String
    var capturedAt: Date
    var modeledPercents: [String: Double]
    var drivers: [String: [FundDriver]]
}

struct FundRow: Identifiable, Sendable {
    let holding: Holding
    let estimate: FundEstimate?
    let freshness: EstimateFreshness

    var id: String { holding.id }
    var todayProfit: Double {
        guard hasData else { return 0 }
        return holding.marketValue * estimatePercent / 100
    }
    var holdingProfit: Double {
        holding.holdingProfit + todayProfit
    }
    var holdingReturnPercent: Double {
        let cost = holding.marketValue - holding.holdingProfit
        guard cost != 0 else { return 0 }
        return holdingProfit / cost * 100
    }
    var estimatePercent: Double {
        estimate?.estimatePercent ?? 0
    }
    var dataSource: FundDataSource {
        estimate?.dataSource ?? .estimate
    }
    var hasData: Bool {
        estimate?.isCurrentDay == true
    }
    var freshnessIsFresh: Bool {
        if case .fresh = freshness { return true }
        return false
    }
}

struct MarketIndexQuote: Sendable {
    let name: String
    let price: Double
    let change: Double
    let changePercent: Double
    let updatedAt: String
}

struct MarketIndexCandle: Identifiable, Sendable {
    let date: String
    let open: Double
    let close: Double
    let high: Double
    let low: Double

    var id: String { date }
}

struct MarketFundFlow: Sendable {
    let marketNetInflow: Double
    let shanghaiNetInflow: Double
    let shenzhenNetInflow: Double
    let source: String
    let updatedAt: Date
}

struct MarketIndexOverview: Sendable {
    let quote: MarketIndexQuote?
    let candles: [MarketIndexCandle]
    let fundFlow: MarketFundFlow?
}

struct MainlineETFRecommendation: Codable, Identifiable, Sendable {
    let rank: Int
    let code: String
    let name: String
    let theme: String
    let score: Double
    let price: Double
    let todayReturn: Double
    let fiveDayReturn: Double
    let twentyDayReturn: Double
    let amountWan: Double
    let matchedBoard: String?
    let boardChange: Double?
    let boardFlowYi: Double?
    let boardBreadth: Double?
    let reasons: [String]
    let risk: String
    let invalidation: String
    let recentCloses: [Double]

    var id: String { code }
}

struct MainlineRecommendationSnapshot: Codable, Sendable {
    let updatedAt: Date
    let marketDate: String
    let universeCount: Int
    let sourceStatus: String
    let candidates: [MainlineETFRecommendation]
    let benchmarkCode: String?
    let benchmarkName: String?
    let benchmarkPrice: Double?
}

struct RecommendationEvaluation: Codable, Identifiable, Sendable {
    let marketDate: String
    let code: String
    let name: String
    let theme: String
    let rank: Int
    let horizon: Int
    let targetDate: String
    let returnPercent: Double
    let benchmarkReturnPercent: Double
    let excessReturnPercent: Double
    let maximumDrawdownPercent: Double
    let priceRuleInvalidated: Bool

    var id: String { "\(marketDate)-\(code)-\(horizon)" }
}

struct RecommendationPerformanceSnapshot: Codable, Sendable {
    let updatedAt: Date
    let benchmarkName: String
    let evaluations: [RecommendationEvaluation]
}

@MainActor
final class PortfolioModel: ObservableObject {
    @Published private(set) var holdings: [Holding] = []
    @Published private(set) var accountAsset: Double?
    @Published private(set) var accountAssetIncludesTodayProfit = false
    @Published private(set) var snapshotCapturedAt: Date?
    @Published private(set) var estimates: [String: FundEstimate] = [:]
    @Published private(set) var staleEstimateCodes = Set<String>()
    @Published private(set) var missingEstimateCodes = Set<String>()
    @Published private(set) var refreshErrors: [String: String] = [:]
    @Published private(set) var refreshingCodes = Set<String>()
    @Published private(set) var shanghaiIndex: MarketIndexQuote?
    @Published private(set) var shanghaiIndexCandles: [MarketIndexCandle] = []
    @Published private(set) var shanghaiMarketFundFlow: MarketFundFlow?
    @Published private(set) var tradingState: TradingSessionState = TradingCalendar.state()
    @Published private(set) var history: [PortfolioHistoryPoint] = []
    @Published private(set) var accuracyReports: [String: EstimateAccuracyReport] = [:]
    @Published private(set) var dailyReviews: [DailyReview] = []
    @Published private(set) var recommendationSnapshot: MainlineRecommendationSnapshot?
    @Published private(set) var recommendationHistory: [MainlineRecommendationSnapshot] = []
    @Published private(set) var recommendationPerformance: RecommendationPerformanceSnapshot?
    @Published private(set) var portfolioIntelligence: PortfolioIntelligenceSnapshot?
    @Published private(set) var portfolioBenchmarkAnalytics: PortfolioBenchmarkAnalyticsSnapshot?
    @Published private(set) var fundComparisonSnapshot: FundComparisonSnapshot?
    @Published private(set) var dailyPortfolioBriefs: [DailyPortfolioBrief] = []
    @Published private(set) var portfolioDisciplineStatus: PortfolioDisciplineStatus?
    @Published private(set) var clientAlerts: [ClientAlert] = []
    @Published private(set) var activeClientAlert: ClientAlert?
    @Published private(set) var fundImportantEvents: [FundImportantEvent] = []
    @Published private(set) var isRefreshingFundImportantEvents = false
    @Published private(set) var fundImportantEventsError: String?
    @Published private(set) var isRefreshingRecommendations = false
    @Published private(set) var isRefreshingRecommendationPerformance = false
    @Published private(set) var recommendationError: String?
    @Published private(set) var recommendationPerformanceError: String?
    @Published private(set) var portfolioIntelligenceError: String?
    @Published private(set) var isRefreshingPortfolioIntelligence = false
    @Published private(set) var isRefreshingPortfolioBenchmark = false
    @Published private(set) var portfolioBenchmarkError: String?
    @Published private(set) var isRefreshingFundComparison = false
    @Published private(set) var fundComparisonError: String?
    @Published private(set) var persistenceError: String?
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastError: String?
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var signalPulseID = 0

    private let service = FundEstimateService()
    private let indexService = MarketIndexService()
    private let recommendationService = MainlineETFService()
    private let portfolioIntelligenceService = PortfolioIntelligenceService()
    private let portfolioBenchmarkMarketService = PortfolioBenchmarkMarketService()
    private let fundComparisonService = FundComparisonService()
    private let fundImportantEventService = FundImportantEventService()
    private var lastSignalProfit: Double?
    private var dailyReviewDrafts: [String: DailyReviewDraft] = [:]
    private var portfolioDisciplineState: PortfolioDisciplineState?
    private var fundImportantEventSnapshot: FundImportantEventSnapshot?
    var onEstimatesUpdated: (([String: FundEstimate], [String: FundEstimate], Set<String>) -> Void)?
    var onNewFundImportantEvents: (([FundImportantEvent]) -> Void)?

    var unreadClientAlertCount: Int {
        clientAlerts.filter { !$0.isRead }.count
    }

    var unreadFundImportantEventCount: Int {
        fundImportantEvents.filter { !$0.isRead }.count
    }

    var rows: [FundRow] {
        holdings.map { holding in
            let freshness: EstimateFreshness
            if missingEstimateCodes.contains(holding.code) {
                freshness = .missing
            } else if staleEstimateCodes.contains(holding.code) {
                freshness = .stale
            } else {
                freshness = .fresh
            }
            return FundRow(holding: holding, estimate: estimates[holding.code], freshness: freshness)
        }
    }

    var totalAssets: Double {
        PortfolioMath.totalAssets(
            accountAsset: accountAsset,
            importedAssets: importedAssets,
            todayProfit: todayProfit,
            snapshotIncludesTodayProfit: snapshotAlreadyIncludesTodayProfit
        )
    }

    var importedAssets: Double {
        holdings.reduce(0) { $0 + $1.marketValue }
    }

    var todayProfit: Double {
        rows.reduce(0) { $0 + $1.todayProfit }
    }

    var holdingProfit: Double {
        rows.reduce(0) { $0 + $1.holdingProfit }
    }

    var allFundsOfficial: Bool {
        dataComplete && holdings.allSatisfy { estimates[$0.code]?.dataSource == .official }
    }

    var hasModeledEstimate: Bool {
        rows.contains { $0.hasData && $0.dataSource == .modeled }
    }

    var updatedFundCount: Int {
        holdings.filter { holding in
            estimates[holding.code] != nil &&
                !staleEstimateCodes.contains(holding.code) &&
                !missingEstimateCodes.contains(holding.code)
        }.count
    }

    var dataComplete: Bool {
        !holdings.isEmpty && updatedFundCount == holdings.count
    }

    var hasAnyEstimate: Bool {
        rows.contains(where: \.hasData)
    }

    var hasRecentOfficialData: Bool {
        holdings.contains { estimates[$0.code]?.dataSource == .official }
    }

    var dataCompletenessText: String {
        "已更新 \(updatedFundCount)/\(holdings.count)"
    }

    var degradedDataSourceMessage: String? {
        if let persistenceError { return persistenceError }
        if let portfolioIntelligenceError { return portfolioIntelligenceError }
        if let portfolioBenchmarkError { return portfolioBenchmarkError }
        if let fundComparisonError { return fundComparisonError }
        if let fundImportantEventsError { return fundImportantEventsError }
        if !missingEstimateCodes.isEmpty {
            return "\(missingEstimateCodes.count) 只基金暂无可用估值"
        }
        if !staleEstimateCodes.isEmpty {
            return "\(staleEstimateCodes.count) 只基金正在显示缓存数据"
        }
        if !refreshErrors.isEmpty {
            return refreshErrors.values.sorted().first
        }
        return nil
    }

    var sevenDayAssetChange: Double? {
        assetChange(sinceDays: 7)
    }

    var thirtyDayAssetChange: Double? {
        assetChange(sinceDays: 30)
    }

    var todayProfitChange: Double? {
        let todayPoints = historyPoints(days: 1)
        guard let first = todayPoints.first, let latest = todayPoints.last, first.capturedAt != latest.capturedAt else {
            return nil
        }
        return latest.todayProfit - first.todayProfit
    }

    var latestHistoryPoint: PortfolioHistoryPoint? {
        history.last
    }

    var combinedAccuracyReport: EstimateAccuracyReport {
        let samples = accuracyReports.values
            .flatMap(\.samples)
            .sorted { $0.date < $1.date }
        return EstimateAccuracyReport(samples: Array(samples.suffix(20)))
    }

    func historyPoints(days: Int) -> [PortfolioHistoryPoint] {
        let cutoff = Date().addingTimeInterval(TimeInterval(-days * 24 * 60 * 60))
        let points = history.filter { $0.capturedAt >= cutoff }
        return points.isEmpty ? history : points
    }

    var riskTips: [String] {
        var tips: [String] = []
        let assets = importedAssets
        if assets > 0, let row = rows.max(by: { $0.holding.marketValue < $1.holding.marketValue }) {
            let weight = row.holding.marketValue / assets * 100
            if weight >= 45 {
                tips.append("\(shortFundName(row.holding.name)) 仓位偏高 \(plainPercent(weight))")
            }
        }
        for row in rows where row.hasData && abs(row.estimatePercent) >= 5 {
            tips.append("\(shortFundName(row.holding.name)) 波动 \(signedPlainPercent(row.estimatePercent))")
        }
        if let downName = firstConsecutiveDownFundName() {
            tips.append("\(shortFundName(downName)) 连续下跌")
        }
        return Array(tips.prefix(2))
    }

    private var snapshotAlreadyIncludesTodayProfit: Bool {
        guard accountAssetIncludesTodayProfit, let snapshotCapturedAt else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar.isDate(snapshotCapturedAt, inSameDayAs: Date())
    }

    func load() {
        persistenceError = nil
        do {
            let snapshot = try PortfolioModel.loadSnapshot()
            holdings = snapshot.holdings
            accountAsset = snapshot.accountAsset
            accountAssetIncludesTodayProfit = snapshot.accountAssetIncludesTodayProfit ?? false
            snapshotCapturedAt = snapshot.capturedAt
            let holdingCodes = Set(holdings.map(\.code))
            estimates = loadPersisted("估值缓存", fallback: [:]) {
                try PortfolioModel.loadEstimateCache()
            }.filter { holdingCodes.contains($0.key) }
            history = loadPersisted("组合历史", fallback: []) {
                try PortfolioModel.loadHistory()
            }
            dailyReviews = loadPersisted("每日复盘", fallback: []) {
                try PortfolioModel.loadDailyReviews()
            }
            dailyReviewDrafts = loadPersisted("每日复盘草稿", fallback: [:]) {
                try PortfolioModel.loadDailyReviewDrafts()
            }
            recommendationSnapshot = loadPersisted(
                "推荐快照",
                fallback: MainlineRecommendationSnapshot?.none
            ) {
                try PortfolioModel.loadRecommendationSnapshot()
            }
            recommendationHistory = loadPersisted("推荐历史", fallback: []) {
                try PortfolioModel.loadRecommendationHistory()
            }
            recommendationPerformance = loadPersisted(
                "推荐复盘",
                fallback: RecommendationPerformanceSnapshot?.none
            ) {
                try PortfolioModel.loadRecommendationPerformance()
            }
            portfolioIntelligence = loadPersisted(
                "持仓穿透缓存",
                fallback: PortfolioIntelligenceSnapshot?.none
            ) {
                try PortfolioModel.loadPortfolioIntelligence()
            }
            portfolioBenchmarkAnalytics = loadPersisted(
                "组合基准缓存",
                fallback: PortfolioBenchmarkAnalyticsSnapshot?.none
            ) {
                try PortfolioModel.loadPortfolioBenchmarkAnalytics()
            }
            fundComparisonSnapshot = loadPersisted(
                "基金比较缓存",
                fallback: FundComparisonSnapshot?.none
            ) {
                try PortfolioModel.loadFundComparisonSnapshot()
            }
            dailyPortfolioBriefs = loadPersisted("组合简报", fallback: []) {
                try PortfolioModel.loadDailyPortfolioBriefs()
            }
            if let latestBrief = dailyPortfolioBriefs.last {
                persist("小组件快照") {
                    try FundWidgetSnapshotStore.save(FundWidgetSnapshot(brief: latestBrief))
                }
            }
            portfolioDisciplineState = loadPersisted(
                "纪律提醒状态",
                fallback: PortfolioDisciplineState?.none
            ) {
                try PortfolioModel.loadPortfolioDisciplineState()
            }
            fundImportantEventSnapshot = loadPersisted(
                "基金事件",
                fallback: FundImportantEventSnapshot?.none
            ) {
                try PortfolioModel.loadFundImportantEventSnapshot()
            }
            if var snapshot = fundImportantEventSnapshot {
                snapshot.events = snapshot.events.filter { holdingCodes.contains($0.fundCode) }
                fundImportantEventSnapshot = snapshot
            }
            fundImportantEvents = fundImportantEventSnapshot?.events ?? []
            let storedClientAlerts = loadPersisted("提醒记录", fallback: []) {
                try PortfolioModel.loadClientAlerts()
            }
            if ProcessInfo.processInfo.environment["FUNDNOTCH_ALERT_PREVIEW"] == "1" {
                clientAlerts = storedClientAlerts.filter { $0.dedupeKey != "preview" }
                installClientAlertPreview()
            } else {
                clientAlerts = storedClientAlerts.filter { $0.dedupeKey != "preview" }
                if clientAlerts.count != storedClientAlerts.count {
                    persist("提醒记录") {
                        try PortfolioModel.saveClientAlerts(clientAlerts)
                    }
                }
            }
            if let recommendationSnapshot {
                recordRecommendationSnapshot(recommendationSnapshot)
            }
            refreshAccuracyReports()
            staleEstimateCodes = Set(estimates.keys)
            missingEstimateCodes = holdingCodes.subtracting(estimates.keys)
            refreshErrors = [:]
            Task {
                async let estimatesRefresh: Void = refresh()
                async let intelligenceRefresh: Void = refreshPortfolioIntelligence()
                async let eventRefresh: Void = refreshFundImportantEvents()
                await refreshRecommendationsIfNeeded(force: recommendationSnapshot == nil)
                await refreshRecommendationPerformanceIfNeeded()
                _ = await estimatesRefresh
                _ = await intelligenceRefresh
                _ = await eventRefresh
            }
        } catch {
            lastError = "持仓读取失败：\(error.localizedDescription)"
        }
    }

    func refresh() async {
        guard !holdings.isEmpty else { return }
        tradingState = TradingCalendar.state()
        isRefreshing = true
        lastError = nil
        let holdingCodes = Set(holdings.map(\.code))
        refreshingCodes = holdingCodes
        defer {
            refreshingCodes = []
            isRefreshing = false
        }

        let overview = await indexService.fetchShanghaiOverview()
        if let quote = overview.quote {
            shanghaiIndex = quote
        }
        shanghaiIndexCandles = overview.candles
        shanghaiMarketFundFlow = overview.fundFlow

        var nextEstimates = estimates.filter { holdingCodes.contains($0.key) }
        var nextErrors = refreshErrors.filter { holdingCodes.contains($0.key) }
        var freshCodes = Set<String>()
        if tradingState.allowsIntradayRefresh {
            for holding in holdings {
                do {
                    let estimate = try await service.fetchEstimate(code: holding.code)
                    nextEstimates[holding.code] = estimate
                    if estimate.isCurrentDay {
                        nextErrors.removeValue(forKey: holding.code)
                        freshCodes.insert(holding.code)
                    } else {
                        nextErrors[holding.code] = "盘中估值已停止，当前显示最近官方净值"
                    }
                } catch {
                    nextErrors[holding.code] = error.localizedDescription
                    lastError = "部分估值刷新失败：\(error.localizedDescription)"
                }
            }
        } else {
            freshCodes = holdingCodes.intersection(nextEstimates.keys)
            nextErrors = nextErrors.filter { !holdingCodes.contains($0.key) }
            lastError = nil
        }

        let previousEstimates = estimates
        updateDailyReviewDraft(from: previousEstimates)
        let unsuccessfulCodes = holdingCodes.subtracting(freshCodes)
        staleEstimateCodes = unsuccessfulCodes.intersection(nextEstimates.keys)
        missingEstimateCodes = unsuccessfulCodes.subtracting(nextEstimates.keys)
        refreshErrors = nextErrors
        estimates = nextEstimates
        evaluateClientAlerts(previous: previousEstimates, current: nextEstimates)
        evaluatePortfolioDiscipline()
        refreshAccuracyReports()
        updateDailyReviewDraft(from: nextEstimates)
        finalizeDailyReviewIfPossible()
        evaluateWatchedClientAlerts()
        triggerSignalPulseIfNeeded()
        persist("估值缓存") {
            try PortfolioModel.saveEstimateCache(nextEstimates)
        }
        appendHistoryPoint()
        onEstimatesUpdated?(previousEstimates, nextEstimates, freshCodes)
        lastUpdated = Date()
        await refreshRecommendationsIfNeeded()
        await refreshPortfolioBenchmarkAnalytics()
        updateDailyPortfolioBrief()
    }

    func refreshPortfolioIntelligence() async {
        guard !holdings.isEmpty, !isRefreshingPortfolioIntelligence else { return }
        isRefreshingPortfolioIntelligence = true
        portfolioIntelligenceError = nil
        defer { isRefreshingPortfolioIntelligence = false }

        let snapshot = await portfolioIntelligenceService.fetch(holdings: holdings)
        portfolioIntelligence = snapshot
        do {
            try PortfolioModel.savePortfolioIntelligence(snapshot)
        } catch {
            portfolioIntelligenceError = "持仓穿透缓存写入失败：\(error.localizedDescription)"
        }
        if snapshot.benchmarkProfiles.isEmpty && snapshot.stockExposures.isEmpty {
            portfolioIntelligenceError = snapshot.warnings.first ?? "持仓穿透数据暂不可用"
        }
        await refreshPortfolioBenchmarkAnalytics()
        await refreshFundComparisonIfNeeded()
        updateDailyPortfolioBrief()
    }

    func refreshFundImportantEvents() async {
        guard !holdings.isEmpty, !isRefreshingFundImportantEvents else { return }
        isRefreshingFundImportantEvents = true
        fundImportantEventsError = nil
        defer { isRefreshingFundImportantEvents = false }

        let result = await fundImportantEventService.fetch(holdings: holdings)
        guard !result.events.isEmpty || result.errors.isEmpty else {
            fundImportantEventsError = "基金公告暂不可用：\(result.errors.first ?? "未知错误")"
            return
        }
        let merged = FundImportantEventMerger.merge(
            fetched: result.events,
            existing: fundImportantEventSnapshot,
            now: Date()
        )
        fundImportantEventSnapshot = merged.snapshot
        fundImportantEvents = merged.snapshot.events
        persist("基金事件") {
            try PortfolioModel.saveFundImportantEventSnapshot(merged.snapshot)
        }
        if !result.errors.isEmpty {
            fundImportantEventsError = "\(result.errors.count) 只基金公告刷新失败，其他基金已更新"
        }
        if !merged.newNotifiableEvents.isEmpty {
            onNewFundImportantEvents?(merged.newNotifiableEvents)
        }
    }

    func refreshPortfolioBenchmarkAnalytics() async {
        guard let portfolioIntelligence,
              !holdings.isEmpty,
              !isRefreshingPortfolioBenchmark else { return }
        isRefreshingPortfolioBenchmark = true
        portfolioBenchmarkError = nil
        defer { isRefreshingPortfolioBenchmark = false }

        let configuration = PortfolioBenchmarkPlanner.makeConfiguration(
            holdings: holdings,
            profiles: portfolioIntelligence.benchmarkProfiles
        )
        let symbols = Set(configuration.components.compactMap(\.quoteSymbol))
        let marketChanges: [String: Double]
        do {
            marketChanges = try await portfolioBenchmarkMarketService.fetchChanges(symbols: symbols)
        } catch {
            marketChanges = [:]
            portfolioBenchmarkError = "组合基准行情暂不可用，压力测试仍可使用"
        }
        let snapshot = PortfolioBenchmarkCalculator.makeSnapshot(
            holdings: holdings,
            estimatePercents: Dictionary(uniqueKeysWithValues: rows.compactMap { row in
                guard row.hasData else { return nil }
                return (row.holding.code, row.estimatePercent)
            }),
            configuration: configuration,
            marketChanges: marketChanges,
            broadBenchmarkReturn: marketChanges["sh000300"]
        )
        portfolioBenchmarkAnalytics = snapshot
        do {
            try PortfolioModel.savePortfolioBenchmarkAnalytics(snapshot)
        } catch {
            portfolioBenchmarkError = "组合基准缓存写入失败：\(error.localizedDescription)"
        }
    }

    func refreshFundComparisonIfNeeded(force: Bool = false) async {
        let currentCodes = Set(holdings.map(\.code))
        if !force,
           let snapshot = fundComparisonSnapshot,
           Set(snapshot.items.map(\.code)) == currentCodes,
           Date().timeIntervalSince(snapshot.updatedAt) < 12 * 60 * 60 {
            return
        }
        guard let portfolioIntelligence,
              !holdings.isEmpty,
              !isRefreshingFundComparison else { return }
        isRefreshingFundComparison = true
        fundComparisonError = nil
        defer { isRefreshingFundComparison = false }

        let profiles = Dictionary(
            uniqueKeysWithValues: portfolioIntelligence.benchmarkProfiles.map { ($0.fundCode, $0) }
        )
        let inputs = rows.map { row in
            let profile = profiles[row.holding.code]
            return FundComparisonHoldingInput(
                code: row.holding.code,
                name: row.holding.name,
                marketValue: row.holding.marketValue,
                holdingReturnPercent: row.holdingReturnPercent,
                todayReturnPercent: row.hasData ? row.estimatePercent : nil,
                fundType: profile?.fundType ?? "未分类",
                benchmarkName: profile?.matchedBenchmarkName ?? "暂无专业基准",
                officialBenchmark: profile?.officialBenchmark ?? ""
            )
        }
        let snapshot = await fundComparisonService.fetch(inputs: inputs)
        fundComparisonSnapshot = snapshot
        if snapshot.items.allSatisfy({ $0.performance == nil }) {
            fundComparisonError = snapshot.warnings.first ?? "基金历史净值暂不可用"
        }
        persist("基金比较缓存") {
            try PortfolioModel.saveFundComparisonSnapshot(snapshot)
        }
    }

    func refresh(code: String) async {
        guard holdings.contains(where: { $0.code == code }), !refreshingCodes.contains(code) else { return }
        refreshingCodes.insert(code)
        defer { refreshingCodes.remove(code) }

        let previousEstimates = estimates
        updateDailyReviewDraft(from: previousEstimates)
        do {
            let estimate = try await service.fetchEstimate(code: code)
            estimates[code] = estimate
            evaluateClientAlerts(previous: previousEstimates, current: estimates)
            evaluatePortfolioDiscipline()
            refreshAccuracyReports()
            updateDailyReviewDraft(from: estimates)
            finalizeDailyReviewIfPossible()
            evaluateWatchedClientAlerts()
            if estimate.isCurrentDay {
                staleEstimateCodes.remove(code)
                missingEstimateCodes.remove(code)
                refreshErrors.removeValue(forKey: code)
            } else {
                staleEstimateCodes.insert(code)
                missingEstimateCodes.remove(code)
                refreshErrors[code] = "盘中估值已停止，当前显示最近官方净值"
            }
            triggerSignalPulseIfNeeded()
            persist("估值缓存") {
                try PortfolioModel.saveEstimateCache(estimates)
            }
            appendHistoryPoint()
            lastUpdated = Date()
            let holdingCodes = Set(holdings.map(\.code))
            let currentlyFreshCodes = holdingCodes
                .subtracting(staleEstimateCodes)
                .subtracting(missingEstimateCodes)
            onEstimatesUpdated?(previousEstimates, estimates, currentlyFreshCodes)
            await refreshPortfolioBenchmarkAnalytics()
            updateDailyPortfolioBrief()
        } catch {
            refreshErrors[code] = error.localizedDescription
            if estimates[code] == nil {
                missingEstimateCodes.insert(code)
            } else {
                staleEstimateCodes.insert(code)
            }
        }
    }

    private func updateDailyPortfolioBrief(now: Date = Date()) {
        guard !holdings.isEmpty, hasAnyEstimate else { return }
        let status: DailyPortfolioBriefStatus
        if allFundsOfficial,
           rows.allSatisfy({ $0.estimate?.isCurrentDay == true }) {
            status = .official
        } else if tradingState.allowsIntradayRefresh, hasAnyEstimate {
            status = .intradayEstimate
        } else {
            status = .snapshot
        }
        let benchmark = portfolioBenchmarkAnalytics
        let worstStress = benchmark?.stressResults.min {
            $0.estimatedAssetChange < $1.estimatedAssetChange
        }
        let highestPosition = portfolioDisciplineStatus?.highestPositionFund
        let maximumOverlap = portfolioIntelligence?.overlaps.max {
            $0.overlapPercent < $1.overlapPercent
        }
        var warnings = Array(refreshErrors.values.sorted().prefix(2))
        warnings.append(contentsOf: Array((portfolioIntelligence?.warnings ?? []).prefix(1)))
        warnings.append(contentsOf: Array((benchmark?.warnings ?? []).prefix(1)))
        let brief = DailyPortfolioBriefBuilder.make(
            input: DailyPortfolioBriefInput(
                date: shanghaiDateString(now),
                generatedAt: now,
                status: status,
                totalAssets: totalAssets,
                funds: rows.map { row in
                    DailyBriefFundInput(
                        code: row.holding.code,
                        name: row.holding.name,
                        marketValue: row.holding.marketValue,
                        todayReturnPercent: row.hasData ? row.estimatePercent : nil,
                        isCurrentDay: row.hasData
                    )
                },
                customBenchmarkReturn: benchmark?.customBenchmarkReturnPercent,
                broadBenchmarkReturn: benchmark?.broadBenchmarkReturnPercent,
                customExcessReturn: benchmark?.customExcessReturnPercent,
                broadExcessReturn: benchmark?.broadExcessReturnPercent,
                benchmarkCoveragePercent: benchmark?.quoteCoveragePercent,
                shanghaiIndexReturn: shanghaiIndex?.changePercent,
                marketNetInflow: shanghaiMarketFundFlow?.marketNetInflow,
                portfolioDrawdownPercent: portfolioDisciplineStatus?.portfolioDrawdownPercent,
                highestPositionPercent: highestPosition?.positionPercent,
                highestPositionName: highestPosition?.name,
                maximumOverlapPercent: maximumOverlap?.overlapPercent,
                maximumOverlapNames: maximumOverlap.map {
                    "\(shortAlertFundName($0.firstFundName))与\(shortAlertFundName($0.secondFundName))"
                },
                worstStressName: worstStress?.name,
                worstStressLoss: worstStress?.estimatedAssetChange,
                dataWarnings: warnings
            )
        )
        var next = dailyPortfolioBriefs.filter { $0.date != brief.date }
        next.append(brief)
        dailyPortfolioBriefs = Array(next.sorted { $0.date < $1.date }.suffix(180))
        persist("组合简报") {
            try PortfolioModel.saveDailyPortfolioBriefs(dailyPortfolioBriefs)
        }
        persist("小组件快照") {
            try FundWidgetSnapshotStore.save(FundWidgetSnapshot(brief: brief))
        }
    }

    func refreshRecommendationsIfNeeded(force: Bool = false) async {
        if !force,
           let updatedAt = recommendationSnapshot?.updatedAt,
           Date().timeIntervalSince(updatedAt) < 20 * 60 {
            return
        }
        guard !isRefreshingRecommendations else { return }
        isRefreshingRecommendations = true
        recommendationError = nil
        defer { isRefreshingRecommendations = false }
        do {
            let snapshot = try await recommendationService.fetch()
            recommendationSnapshot = snapshot
            persist("推荐快照") {
                try PortfolioModel.saveRecommendationSnapshot(snapshot)
            }
            recordRecommendationSnapshot(snapshot)
            await refreshRecommendationPerformanceIfNeeded(force: force)
        } catch {
            recommendationError = error.localizedDescription
        }
    }

    func refreshRecommendationPerformanceIfNeeded(force: Bool = false) async {
        if !force,
           let updatedAt = recommendationPerformance?.updatedAt,
           Date().timeIntervalSince(updatedAt) < 60 * 60 {
            return
        }
        guard !recommendationHistory.isEmpty,
              !isRefreshingRecommendationPerformance else { return }
        isRefreshingRecommendationPerformance = true
        recommendationPerformanceError = nil
        defer { isRefreshingRecommendationPerformance = false }
        do {
            let performance = try await recommendationService.evaluate(snapshots: recommendationHistory)
            recommendationPerformance = performance
            persist("推荐复盘") {
                try PortfolioModel.saveRecommendationPerformance(performance)
            }
        } catch {
            recommendationPerformanceError = error.localizedDescription
        }
    }

    private func recordRecommendationSnapshot(_ snapshot: MainlineRecommendationSnapshot) {
        var next = recommendationHistory.filter { $0.marketDate != snapshot.marketDate }
        next.append(snapshot)
        recommendationHistory = Array(next.sorted { $0.marketDate < $1.marketDate }.suffix(120))
        persist("推荐历史") {
            try PortfolioModel.saveRecommendationHistory(recommendationHistory)
        }
    }

    private func persist(_ label: String, operation: () throws -> Void) {
        do {
            try operation()
        } catch {
            persistenceError = "\(label)保存失败：\(error.localizedDescription)"
        }
    }

    private func loadPersisted<T>(
        _ label: String,
        fallback: T,
        operation: () throws -> T
    ) -> T {
        do {
            return try operation()
        } catch {
            persistenceError = "\(label)读取失败：\(error.localizedDescription)"
            return fallback
        }
    }

    func replaceHoldings(
        _ nextHoldings: [Holding],
        accountAsset: Double?,
        accountAssetIncludesTodayProfit: Bool,
        capturedAt: Date
    ) throws {
        let url = try PortfolioModel.holdingsSupportURL()
        let snapshot = PortfolioSnapshot(
            accountAsset: accountAsset,
            accountAssetIncludesTodayProfit: accountAssetIncludesTodayProfit,
            capturedAt: capturedAt,
            holdings: nextHoldings
        )
        try PersistenceStore.save(snapshot, to: url, dateEncodingStrategy: .iso8601)
        load()
    }

    func saveManualHoldings(
        _ nextHoldings: [Holding],
        accountAsset: Double?,
        accountAssetIncludesTodayProfit: Bool
    ) throws {
        try replaceHoldings(
            nextHoldings,
            accountAsset: accountAsset,
            accountAssetIncludesTodayProfit: accountAssetIncludesTodayProfit,
            capturedAt: Date()
        )
    }

    private static func loadSnapshot() throws -> PortfolioSnapshot {
        let fileManager = FileManager.default
        let supportPath = try holdingsSupportURL()
        let editablePath = URL(fileURLWithPath: fileManager.currentDirectoryPath)
            .appendingPathComponent("Data/holdings.json")

        let appResourceURL = Bundle.main.url(forResource: "holdings", withExtension: "json")
        let url: URL
        if fileManager.fileExists(atPath: supportPath.path) {
            url = supportPath
        } else if fileManager.fileExists(atPath: editablePath.path) {
            url = editablePath
        } else if let appResourceURL {
            url = appResourceURL
        } else {
            throw CocoaError(.fileNoSuchFile)
        }

        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let snapshot = try? decoder.decode(PortfolioSnapshot.self, from: data) {
            return snapshot
        }
        return PortfolioSnapshot(
            accountAsset: nil,
            accountAssetIncludesTodayProfit: nil,
            capturedAt: nil,
            holdings: try decoder.decode([Holding].self, from: data)
        )
    }

    private static func holdingsSupportURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/holdings.json")
    }

    private static func estimateCacheURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/estimate-cache.json")
    }

    private static func historyURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/history.json")
    }

    private static func dailyReviewsURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/daily-reviews.json")
    }

    private static func dailyReviewDraftsURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/daily-review-drafts.json")
    }

    private static func recommendationSnapshotURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/mainline-recommendations.json")
    }

    private static func recommendationHistoryURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/recommendation-history.json")
    }

    private static func recommendationPerformanceURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/recommendation-performance.json")
    }

    private static func clientAlertsURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/client-alerts.json")
    }

    private static func fundImportantEventsURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/fund-important-events.json")
    }

    private static func portfolioIntelligenceURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/portfolio-intelligence.json")
    }

    private static func portfolioBenchmarkAnalyticsURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/portfolio-benchmark-analytics.json")
    }

    private static func portfolioDisciplineStateURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/portfolio-discipline-state.json")
    }

    private static func fundComparisonSnapshotURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/fund-comparison.json")
    }

    private static func dailyPortfolioBriefsURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("FundNotch/daily-portfolio-briefs.json")
    }

    private static func loadPortfolioIntelligence() throws -> PortfolioIntelligenceSnapshot? {
        let url = try portfolioIntelligenceURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try PersistenceStore.load(
            PortfolioIntelligenceSnapshot.self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    private static func savePortfolioIntelligence(_ snapshot: PortfolioIntelligenceSnapshot) throws {
        try PersistenceStore.save(
            snapshot,
            to: portfolioIntelligenceURL(),
            dateEncodingStrategy: .iso8601
        )
    }

    private static func loadPortfolioBenchmarkAnalytics() throws -> PortfolioBenchmarkAnalyticsSnapshot? {
        let url = try portfolioBenchmarkAnalyticsURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try PersistenceStore.load(
            PortfolioBenchmarkAnalyticsSnapshot.self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    private static func savePortfolioBenchmarkAnalytics(
        _ snapshot: PortfolioBenchmarkAnalyticsSnapshot
    ) throws {
        try PersistenceStore.save(
            snapshot,
            to: portfolioBenchmarkAnalyticsURL(),
            dateEncodingStrategy: .iso8601
        )
    }

    private static func loadPortfolioDisciplineState() throws -> PortfolioDisciplineState? {
        let url = try portfolioDisciplineStateURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try PersistenceStore.load(
            PortfolioDisciplineState.self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    private static func savePortfolioDisciplineState(_ state: PortfolioDisciplineState) throws {
        try PersistenceStore.save(
            state,
            to: portfolioDisciplineStateURL(),
            dateEncodingStrategy: .iso8601
        )
    }

    private static func loadFundComparisonSnapshot() throws -> FundComparisonSnapshot? {
        let url = try fundComparisonSnapshotURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try PersistenceStore.load(
            FundComparisonSnapshot.self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    private static func saveFundComparisonSnapshot(_ snapshot: FundComparisonSnapshot) throws {
        try PersistenceStore.save(
            snapshot,
            to: fundComparisonSnapshotURL(),
            dateEncodingStrategy: .iso8601
        )
    }

    private static func loadDailyPortfolioBriefs() throws -> [DailyPortfolioBrief] {
        let url = try dailyPortfolioBriefsURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try PersistenceStore.load(
            [DailyPortfolioBrief].self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    private static func saveDailyPortfolioBriefs(_ briefs: [DailyPortfolioBrief]) throws {
        try PersistenceStore.save(
            briefs,
            to: dailyPortfolioBriefsURL(),
            dateEncodingStrategy: .iso8601
        )
    }

    private static func loadEstimateCache() throws -> [String: FundEstimate] {
        let url = try estimateCacheURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try PersistenceStore.load([String: FundEstimate].self, from: url)
    }

    private static func saveEstimateCache(_ cache: [String: FundEstimate]) throws {
        try PersistenceStore.save(cache, to: estimateCacheURL())
    }

    private static func loadHistory() throws -> [PortfolioHistoryPoint] {
        let url = try historyURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try PersistenceStore.load(
            [PortfolioHistoryPoint].self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    private static func saveHistory(_ history: [PortfolioHistoryPoint]) throws {
        try PersistenceStore.save(history, to: historyURL(), dateEncodingStrategy: .iso8601)
    }

    private static func loadDailyReviews() throws -> [DailyReview] {
        let url = try dailyReviewsURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try PersistenceStore.load([DailyReview].self, from: url, dateDecodingStrategy: .iso8601)
    }

    private static func saveDailyReviews(_ reviews: [DailyReview]) throws {
        try PersistenceStore.save(reviews, to: dailyReviewsURL(), dateEncodingStrategy: .iso8601)
    }

    private static func loadDailyReviewDrafts() throws -> [String: DailyReviewDraft] {
        let url = try dailyReviewDraftsURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try PersistenceStore.load(
            [String: DailyReviewDraft].self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    private static func saveDailyReviewDrafts(_ drafts: [String: DailyReviewDraft]) throws {
        try PersistenceStore.save(drafts, to: dailyReviewDraftsURL(), dateEncodingStrategy: .iso8601)
    }

    private static func loadRecommendationSnapshot() throws -> MainlineRecommendationSnapshot? {
        let url = try recommendationSnapshotURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try PersistenceStore.load(
            MainlineRecommendationSnapshot.self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    private static func saveRecommendationSnapshot(_ snapshot: MainlineRecommendationSnapshot) throws {
        try PersistenceStore.save(
            snapshot,
            to: recommendationSnapshotURL(),
            dateEncodingStrategy: .iso8601
        )
    }

    private static func loadRecommendationHistory() throws -> [MainlineRecommendationSnapshot] {
        let url = try recommendationHistoryURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try PersistenceStore.load(
            [MainlineRecommendationSnapshot].self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    private static func saveRecommendationHistory(_ history: [MainlineRecommendationSnapshot]) throws {
        try PersistenceStore.save(
            history,
            to: recommendationHistoryURL(),
            dateEncodingStrategy: .iso8601
        )
    }

    private static func loadRecommendationPerformance() throws -> RecommendationPerformanceSnapshot? {
        let url = try recommendationPerformanceURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try PersistenceStore.load(
            RecommendationPerformanceSnapshot.self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    private static func saveRecommendationPerformance(_ performance: RecommendationPerformanceSnapshot) throws {
        try PersistenceStore.save(
            performance,
            to: recommendationPerformanceURL(),
            dateEncodingStrategy: .iso8601
        )
    }

    private static func loadClientAlerts() throws -> [ClientAlert] {
        let url = try clientAlertsURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try PersistenceStore.load(
            [ClientAlert].self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    private static func saveClientAlerts(_ alerts: [ClientAlert]) throws {
        try PersistenceStore.save(alerts, to: clientAlertsURL(), dateEncodingStrategy: .iso8601)
    }

    private static func loadFundImportantEventSnapshot() throws -> FundImportantEventSnapshot? {
        let url = try fundImportantEventsURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try PersistenceStore.load(
            FundImportantEventSnapshot.self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    private static func saveFundImportantEventSnapshot(
        _ snapshot: FundImportantEventSnapshot
    ) throws {
        try PersistenceStore.save(
            snapshot,
            to: fundImportantEventsURL(),
            dateEncodingStrategy: .iso8601
        )
    }

    func markClientAlertRead(_ id: UUID) {
        guard let index = clientAlerts.firstIndex(where: { $0.id == id }),
              !clientAlerts[index].isRead else { return }
        clientAlerts[index].isRead = true
        persist("提醒记录") {
            try PortfolioModel.saveClientAlerts(clientAlerts)
        }
    }

    func markAllClientAlertsRead() {
        guard clientAlerts.contains(where: { !$0.isRead }) else { return }
        clientAlerts = clientAlerts.map { alert in
            var next = alert
            next.isRead = true
            return next
        }
        persist("提醒记录") {
            try PortfolioModel.saveClientAlerts(clientAlerts)
        }
    }

    func markFundImportantEventRead(_ id: String) {
        guard var snapshot = fundImportantEventSnapshot,
              let index = snapshot.events.firstIndex(where: { $0.id == id }),
              !snapshot.events[index].isRead else { return }
        snapshot.events[index].isRead = true
        fundImportantEventSnapshot = snapshot
        fundImportantEvents = snapshot.events
        persist("基金事件") {
            try PortfolioModel.saveFundImportantEventSnapshot(snapshot)
        }
    }

    func markAllFundImportantEventsRead() {
        guard var snapshot = fundImportantEventSnapshot,
              snapshot.events.contains(where: { !$0.isRead }) else { return }
        snapshot.events = snapshot.events.map { event in
            var next = event
            next.isRead = true
            return next
        }
        fundImportantEventSnapshot = snapshot
        fundImportantEvents = snapshot.events
        persist("基金事件") {
            try PortfolioModel.saveFundImportantEventSnapshot(snapshot)
        }
    }

    func setClientAlertFeedback(_ id: UUID, feedback: ClientAlertFeedback) {
        guard let index = clientAlerts.firstIndex(where: { $0.id == id }) else { return }
        clientAlerts[index].feedback = feedback
        clientAlerts[index].isRead = true
        if feedback != .watching {
            clientAlerts[index].outcome = nil
        }
        evaluateWatchedClientAlerts()
        persist("提醒记录") {
            try PortfolioModel.saveClientAlerts(clientAlerts)
        }
    }

    func dismissActiveClientAlert() {
        activeClientAlert = nil
    }

    private func evaluateWatchedClientAlerts(now: Date = Date()) {
        guard allFundsOfficial else { return }
        let officialDates = Set(
            estimates.values
                .filter { $0.dataSource == .official }
                .map { String($0.gztime.prefix(10)) }
                .filter { $0.count == 10 }
        )
        guard !officialDates.isEmpty else { return }
        var changed = false
        for index in clientAlerts.indices {
            guard ClientAlertPolicy.canSettle(
                alert: clientAlerts[index],
                officialDates: officialDates
            ),
                  let triggerPortfolioProfit = clientAlerts[index].triggerPortfolioProfit else { continue }

            let finalPortfolioProfit = todayProfit
            let portfolioImpact = finalPortfolioProfit - triggerPortfolioProfit
            var changeAfterAlert: Double?
            var maximumAdverseMove: Double?
            var recovered = false

            if let code = clientAlerts[index].fundCode,
               let triggerReturn = clientAlerts[index].triggerHoldingReturnPercent,
               let row = rows.first(where: { $0.holding.code == code }) {
                changeAfterAlert = row.holdingReturnPercent - triggerReturn
                maximumAdverseMove = changeAfterAlert
                recovered = row.holdingReturnPercent > triggerReturn
            } else if let triggerReturn = clientAlerts[index].triggerPortfolioReturnPercent,
                      let currentReturn = portfolioDisciplineStatus?.portfolioReturnPercent {
                changeAfterAlert = currentReturn - triggerReturn
                maximumAdverseMove = changeAfterAlert
                recovered = currentReturn > triggerReturn
            } else if let code = clientAlerts[index].fundCode,
               let triggerEstimate = clientAlerts[index].triggerEstimatePercent,
               let finalEstimate = estimates[code]?.estimatePercent {
                changeAfterAlert = finalEstimate - triggerEstimate
                let subsequentChanges = history
                    .filter { $0.capturedAt >= clientAlerts[index].createdAt }
                    .compactMap { point in
                        point.fundEstimatePercents[code].map { $0 - triggerEstimate }
                    } + [finalEstimate - triggerEstimate]
                maximumAdverseMove = subsequentChanges.min()
                recovered = finalEstimate >= triggerEstimate
            } else {
                changeAfterAlert = nil
                let subsequentChanges = history
                    .filter { $0.capturedAt >= clientAlerts[index].createdAt }
                    .map { $0.todayProfit - triggerPortfolioProfit } + [portfolioImpact]
                maximumAdverseMove = subsequentChanges.min()
                if triggerPortfolioProfit >= 0 {
                    recovered = finalPortfolioProfit < triggerPortfolioProfit
                } else {
                    recovered = finalPortfolioProfit > triggerPortfolioProfit
                }
            }

            clientAlerts[index].outcome = ClientAlertOutcome(
                evaluatedAt: now,
                changeAfterAlert: changeAfterAlert,
                maximumAdverseMove: maximumAdverseMove,
                portfolioImpact: portfolioImpact,
                recovered: recovered
            )
            changed = true
        }
        if changed {
            persist("提醒复盘") {
                try PortfolioModel.saveClientAlerts(clientAlerts)
            }
        }
    }

    func updatePortfolioDisciplineConfiguration(
        takeProfitPercent: Double,
        drawdownPercent: Double,
        maximumPositionPercent: Double
    ) {
        evaluatePortfolioDiscipline(
            configuration: PortfolioDisciplineConfiguration(
                takeProfitPercent: takeProfitPercent,
                drawdownPercent: drawdownPercent,
                maximumPositionPercent: maximumPositionPercent
            )
        )
    }

    private func evaluatePortfolioDiscipline(
        configuration: PortfolioDisciplineConfiguration? = nil,
        now: Date = Date()
    ) {
        let defaults = UserDefaults.standard
        let configuration = configuration ?? PortfolioDisciplineConfiguration(
            takeProfitPercent: defaults.object(forKey: "disciplineTakeProfitPercent") as? Double
                ?? PortfolioDisciplineConfiguration.default.takeProfitPercent,
            drawdownPercent: defaults.object(forKey: "disciplineDrawdownPercent") as? Double
                ?? PortfolioDisciplineConfiguration.default.drawdownPercent,
            maximumPositionPercent: defaults.object(forKey: "disciplineMaximumPositionPercent") as? Double
                ?? PortfolioDisciplineConfiguration.default.maximumPositionPercent
        )
        let inputs = rows.compactMap { row -> PortfolioDisciplineHolding? in
            let costBasis = row.holding.marketValue - row.holding.holdingProfit
            guard costBasis > 0 else { return nil }
            return PortfolioDisciplineHolding(
                code: row.holding.code,
                name: row.holding.name,
                currentValue: row.holding.marketValue + row.todayProfit,
                costBasis: costBasis,
                returnPercent: row.holdingReturnPercent
            )
        }
        guard !inputs.isEmpty else {
            portfolioDisciplineStatus = nil
            return
        }
        let evaluation = PortfolioDisciplineEvaluator.evaluate(
            holdings: inputs,
            previousState: portfolioDisciplineState,
            configuration: configuration,
            now: now
        )
        portfolioDisciplineState = evaluation.state
        portfolioDisciplineStatus = evaluation.status
        persist("纪律提醒状态") {
            try PortfolioModel.savePortfolioDisciplineState(evaluation.state)
        }

        let generated = evaluation.signals.compactMap { signal -> ClientAlert? in
            let key = "discipline-\(signal.key)"
            guard canCreateClientAlert(key: key, cooldown: 24 * 60 * 60, now: now) else {
                return nil
            }
            let kind: ClientAlertKind = switch signal.kind {
            case .takeProfit: .takeProfit
            case .fundDrawdown: .fundDrawdown
            case .portfolioDrawdown: .portfolioDrawdown
            case .positionLimit: .positionLimit
            }
            return ClientAlert(
                id: UUID(),
                createdAt: now,
                kind: kind,
                severity: signal.isImportant ? .important : .attention,
                title: signal.title,
                summary: signal.summary,
                impact: signal.impact,
                condition: signal.condition,
                fundCode: signal.fundCode,
                fundName: signal.fundName,
                dedupeKey: key,
                isRead: false,
                triggerEstimatePercent: signal.fundCode.flatMap { estimates[$0]?.estimatePercent },
                triggerPortfolioProfit: todayProfit,
                triggerHoldingReturnPercent: signal.holdingReturnPercent,
                triggerPortfolioReturnPercent: signal.portfolioReturnPercent
            )
        }
        guard !generated.isEmpty else { return }
        clientAlerts = Array(
            (generated + clientAlerts)
                .sorted { $0.createdAt > $1.createdAt }
                .prefix(200)
        )
        activeClientAlert = generated.first
        persist("提醒记录") {
            try PortfolioModel.saveClientAlerts(clientAlerts)
        }
    }

    private func evaluateClientAlerts(
        previous: [String: FundEstimate],
        current: [String: FundEstimate],
        now: Date = Date()
    ) {
        guard tradingState.allowsIntradayRefresh else { return }
        var generated: [ClientAlert] = []
        let policy = ClientAlertPolicy.calibrated(from: clientAlerts)
        let threshold = max(
            100,
            UserDefaults.standard.object(forKey: "clientAlertProfitThreshold") as? Double ?? 1_000
        )

        let previousProfit = holdings.reduce(0.0) { result, holding in
            result + holding.marketValue * (previous[holding.code]?.estimatePercent ?? 0) / 100
        }
        let currentProfit = holdings.reduce(0.0) { result, holding in
            result + holding.marketValue * (current[holding.code]?.estimatePercent ?? 0) / 100
        }
        if abs(previousProfit) < threshold, abs(currentProfit) >= threshold {
            let direction = currentProfit >= 0 ? "突破" : "跌破"
            let key = "profit-\(currentProfit >= 0 ? "gain" : "loss")-\(Int(threshold))"
            if canCreateClientAlert(key: key, cooldown: policy.profitCooldown, now: now) {
                generated.append(ClientAlert(
                    id: UUID(),
                    createdAt: now,
                    kind: .profitThreshold,
                    severity: .important,
                    title: "组合收益\(direction) \(signedAlertMoney(currentProfit))",
                    summary: "今日组合收益刚刚跨过你设置的 \(alertMoney(threshold)) 提醒线。",
                    impact: "当前较提醒线相差 \(alertMoney(abs(abs(currentProfit) - threshold)))。",
                    condition: "若收益重新回到提醒线以内，本次信号视为解除。",
                    fundCode: nil,
                    fundName: nil,
                    dedupeKey: key,
                    isRead: false,
                    triggerPortfolioProfit: currentProfit
                ))
            }
        }

        for holding in holdings {
            guard let oldEstimate = previous[holding.code],
                  let newEstimate = current[holding.code],
                  newEstimate.isCurrentDay else { continue }
            let delta = newEstimate.estimatePercent - oldEstimate.estimatePercent
            if delta <= policy.rapidDropThreshold {
                let key = "rapid-drop-\(holding.code)"
                if canCreateClientAlert(key: key, cooldown: policy.rapidDropCooldown, now: now) {
                    let impact = holding.marketValue * delta / 100
                    generated.append(ClientAlert(
                        id: UUID(),
                        createdAt: now,
                        kind: .rapidDrop,
                        severity: .important,
                        title: "\(shortAlertFundName(holding.name))快速回落",
                        summary: "本次刷新估值由 \(signedAlertPercent(oldEstimate.estimatePercent)) 降至 \(signedAlertPercent(newEstimate.estimatePercent))。",
                        impact: "预计使组合收益减少 \(alertMoney(abs(impact)))。",
                        condition: "若下一次刷新不再下行，提醒将自动进入观察状态。",
                        fundCode: holding.code,
                        fundName: holding.name,
                        dedupeKey: key,
                        isRead: false,
                        triggerEstimatePercent: newEstimate.estimatePercent,
                        triggerPortfolioProfit: currentProfit
                    ))
                }
            }

            let previousDrivers = Dictionary(uniqueKeysWithValues: (oldEstimate.drivers ?? []).map { ($0.symbol, $0) })
            for driver in newEstimate.drivers ?? [] where abs(driver.changePercent) >= policy.driverMoveThreshold {
                let previousChange = previousDrivers[driver.symbol]?.changePercent ?? 0
                guard abs(previousChange) < policy.driverMoveThreshold else { continue }
                let key = "driver-\(holding.code)-\(driver.symbol)"
                guard canCreateClientAlert(
                    key: key,
                    cooldown: policy.driverMoveCooldown,
                    now: now
                ) else { continue }
                let impact = holding.marketValue * driver.contributionPercent / 100
                generated.append(ClientAlert(
                    id: UUID(),
                    createdAt: now,
                    kind: .driverMove,
                    severity: abs(driver.changePercent) >= 9 ? .important : .attention,
                    title: "\(driver.name)出现明显异动",
                    summary: "\(driver.name)当前 \(signedAlertPercent(driver.changePercent))，来自 \(shortAlertFundName(holding.name)) 的披露持仓。",
                    impact: "预计影响组合 \(signedAlertMoney(impact))。",
                    condition: "股票涨跌回到 ±5% 内，或基金估值不再受其主导时解除。",
                    fundCode: holding.code,
                    fundName: holding.name,
                    dedupeKey: key,
                    isRead: false,
                    triggerEstimatePercent: newEstimate.estimatePercent,
                    triggerPortfolioProfit: currentProfit
                ))
            }
        }

        guard !generated.isEmpty else { return }
        let merged = (generated + clientAlerts).sorted { $0.createdAt > $1.createdAt }
        clientAlerts = Array(merged.prefix(200))
        activeClientAlert = generated.first
        persist("提醒记录") {
            try PortfolioModel.saveClientAlerts(clientAlerts)
        }
    }

    private func canCreateClientAlert(key: String, cooldown: TimeInterval, now: Date) -> Bool {
        guard let recent = clientAlerts.first(where: { $0.dedupeKey == key }) else { return true }
        return now.timeIntervalSince(recent.createdAt) >= cooldown
    }

    private func installClientAlertPreview(now: Date = Date()) {
        let alert = ClientAlert(
            id: UUID(),
            createdAt: now,
            kind: .rapidDrop,
            severity: .important,
            title: "示例基金A快速回落",
            summary: "20分钟内由 +3.20% 回落至 +1.80%，主要驱动同步转弱。",
            impact: "预计组合收益减少 ¥128.40。",
            condition: "若下一次刷新不再下行，提醒将自动进入观察状态。",
            fundCode: "000000",
            fundName: "示例基金A",
            dedupeKey: "preview",
            isRead: false,
            triggerEstimatePercent: 2.86,
            triggerPortfolioProfit: -3_960
        )
        clientAlerts.insert(alert, at: 0)
        activeClientAlert = alert
    }

    private func alertMoney(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return "¥\(formatter.string(from: NSNumber(value: abs(value))) ?? "0.00")"
    }

    private func signedAlertMoney(_ value: Double) -> String {
        "\(value >= 0 ? "+" : "-")\(alertMoney(value))"
    }

    private func signedAlertPercent(_ value: Double) -> String {
        "\(value >= 0 ? "+" : "-")\(String(format: "%.2f", abs(value)))%"
    }

    private func shortAlertFundName(_ name: String) -> String {
        let shortened = name
            .replacingOccurrences(of: "混合型", with: "")
            .replacingOccurrences(of: "混合", with: "")
            .replacingOccurrences(of: "发起式", with: "")
        return shortened.count > 10 ? "\(shortened.prefix(10))…" : shortened
    }

    private func updateDailyReviewDraft(from sourceEstimates: [String: FundEstimate], now: Date = Date()) {
        let date = shanghaiDateString(now)
        var draft = dailyReviewDrafts[date] ?? DailyReviewDraft(
            date: date,
            capturedAt: now,
            modeledPercents: [:],
            drivers: [:]
        )
        var changed = false
        for holding in holdings {
            guard let estimate = sourceEstimates[holding.code],
                  estimate.isCurrentDay,
                  estimate.dataSource != .official else { continue }
            draft.modeledPercents[holding.code] = estimate.estimatePercent
            if let drivers = estimate.drivers, !drivers.isEmpty {
                draft.drivers[holding.code] = drivers
            }
            changed = true
        }
        guard changed else { return }
        draft.capturedAt = now
        dailyReviewDrafts[date] = draft
        let retainedDates = Set(dailyReviewDrafts.keys.sorted().suffix(8))
        dailyReviewDrafts = dailyReviewDrafts.filter { retainedDates.contains($0.key) }
        persist("每日复盘草稿") {
            try PortfolioModel.saveDailyReviewDrafts(dailyReviewDrafts)
        }
    }

    private func finalizeDailyReviewIfPossible(now: Date = Date()) {
        guard !holdings.isEmpty else { return }
        let date = shanghaiDateString(now)
        guard !dailyReviews.contains(where: { $0.date == date }) else { return }
        guard holdings.allSatisfy({
            guard let estimate = estimates[$0.code] else { return false }
            return estimate.dataSource == .official && estimate.gztime.hasPrefix(date)
        }) else { return }

        let draft = dailyReviewDrafts[date]
        let fundReviews = holdings.compactMap { holding -> DailyFundReview? in
            guard let official = estimates[holding.code] else { return nil }
            let reportSample = accuracyReports[holding.code]?.samples.last(where: { $0.date == date })
            let modeledPercent = draft?.modeledPercents[holding.code] ?? reportSample?.modeledPercent
            return DailyFundReview(
                code: holding.code,
                name: holding.name,
                marketValue: holding.marketValue,
                modeledPercent: modeledPercent,
                actualPercent: official.estimatePercent,
                modeledProfit: modeledPercent.map { holding.marketValue * $0 / 100 },
                actualProfit: holding.marketValue * official.estimatePercent / 100
            )
        }
        guard fundReviews.count == holdings.count,
              let dominantFund = fundReviews.max(by: { abs($0.actualProfit) < abs($1.actualProfit) }) else {
            return
        }

        let pairedFunds = fundReviews.filter { $0.modeledPercent != nil }
        let modeledProfit = pairedFunds.count == fundReviews.count
            ? pairedFunds.compactMap(\.modeledProfit).reduce(0, +)
            : nil
        let meanAbsoluteError = pairedFunds.isEmpty ? nil : pairedFunds.reduce(0) {
            $0 + abs(($1.modeledPercent ?? 0) - $1.actualPercent)
        } / Double(pairedFunds.count)
        let directionHits = pairedFunds.filter { fund in
            guard let modeled = fund.modeledPercent else { return false }
            if abs(modeled) < 0.005, abs(fund.actualPercent) < 0.005 { return true }
            return modeled * fund.actualPercent > 0
        }.count
        let directionHitRate = pairedFunds.isEmpty
            ? nil
            : Double(directionHits) / Double(pairedFunds.count) * 100

        var driverResult: (name: String, fundName: String, change: Double, impact: Double)?
        for holding in holdings {
            for driver in draft?.drivers[holding.code] ?? [] {
                let impact = holding.marketValue * driver.contributionPercent / 100
                if driverResult == nil || abs(impact) > abs(driverResult?.impact ?? 0) {
                    driverResult = (driver.name, holding.name, driver.changePercent, impact)
                }
            }
        }

        let review = DailyReview(
            date: date,
            finalizedAt: now,
            totalAssets: totalAssets,
            modeledProfit: modeledProfit,
            actualProfit: fundReviews.reduce(0) { $0 + $1.actualProfit },
            meanAbsoluteError: meanAbsoluteError,
            directionHitRate: directionHitRate,
            upCount: fundReviews.filter { $0.actualPercent > 0.005 }.count,
            downCount: fundReviews.filter { $0.actualPercent < -0.005 }.count,
            dominantFundCode: dominantFund.code,
            dominantFundName: dominantFund.name,
            dominantFundProfit: dominantFund.actualProfit,
            dominantDriverName: driverResult?.name,
            dominantDriverFundName: driverResult?.fundName,
            dominantDriverChangePercent: driverResult?.change,
            dominantDriverImpact: driverResult?.impact,
            funds: fundReviews
        )
        var next = dailyReviews.filter { $0.date != date }
        next.append(review)
        dailyReviews = Array(next.sorted { $0.date < $1.date }.suffix(180))
        dailyReviewDrafts.removeValue(forKey: date)
        persist("每日复盘") {
            try PortfolioModel.saveDailyReviews(dailyReviews)
            try PortfolioModel.saveDailyReviewDrafts(dailyReviewDrafts)
        }
    }

    private func shanghaiDateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func appendHistoryPoint(now: Date = Date()) {
        guard hasAnyEstimate else { return }
        let point = PortfolioHistoryPoint(
            capturedAt: now,
            totalAssets: totalAssets,
            todayProfit: todayProfit,
            holdingProfit: holdingProfit,
            fundEstimatePercents: Dictionary(uniqueKeysWithValues: rows.compactMap { row in
                guard row.hasData else { return nil }
                return (row.holding.code, row.estimatePercent)
            })
        )
        var next = history
        if let last = next.last, now.timeIntervalSince(last.capturedAt) < 10 * 60 {
            next.removeLast()
        }
        let cutoff = now.addingTimeInterval(-45 * 24 * 60 * 60)
        next.append(point)
        history = next.filter { $0.capturedAt >= cutoff }
        persist("组合历史") {
            try PortfolioModel.saveHistory(history)
        }
    }

    private func refreshAccuracyReports() {
        accuracyReports = Dictionary(
            uniqueKeysWithValues: holdings.compactMap { holding in
                service.accuracyReport(for: holding.code).map { (holding.code, $0) }
            }
        )
    }

    private func triggerSignalPulseIfNeeded() {
        guard hasAnyEstimate else { return }
        let current = todayProfit
        defer { lastSignalProfit = current }
        guard let previous = lastSignalProfit, abs(current - previous) >= 0.01 else { return }
        signalPulseID += 1
    }

    private func assetChange(sinceDays days: Int) -> Double? {
        let points = historyPoints(days: days)
        guard let base = points.first, let latest = points.last, base.capturedAt != latest.capturedAt else { return nil }
        return latest.totalAssets - base.totalAssets
    }

    private func firstConsecutiveDownFundName() -> String? {
        let recent = history.suffix(3)
        guard recent.count == 3 else { return nil }
        for holding in holdings {
            if recent.allSatisfy({ ($0.fundEstimatePercents[holding.code] ?? 0) < 0 }) {
                return holding.name
            }
        }
        return nil
    }

    private func plainPercent(_ value: Double) -> String {
        "\(String(format: "%.1f", value))%"
    }

    private func signedPlainPercent(_ value: Double) -> String {
        "\(String(format: "%.1f", abs(value)))%"
    }

    private func shortFundName(_ name: String) -> String {
        var result = name
        let removableWords = ["混合型证券投资基金", "证券投资基金", "发起式", "灵活配置", "指数", "混合", "精选"]
        for word in removableWords {
            result = result.replacingOccurrences(of: word, with: "")
        }
        if result.count > 8 {
            return "\(result.prefix(8))…"
        }
        return result
    }
}

struct RecognizedLine: Sendable {
    let text: String
    let x: Double
    let y: Double
}

struct FundSearchMatch: Sendable {
    let code: String
    let name: String
}

struct PortfolioImportResult: Sendable {
    let accountAsset: Double?
    let accountAssetWasDetected: Bool
    let capturedAt: Date
    let holdings: [Holding]
}

final class FundSearchService: @unchecked Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func searchBestMatch(for query: String) async throws -> FundSearchMatch? {
        let normalizedQuery = normalize(query)
        guard !normalizedQuery.isEmpty,
              let encoded = normalizedQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://fundsuggest.eastmoney.com/FundSearch/api/FundSearchAPI.ashx?m=1&key=\(encoded)") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        let (data, _) = try await session.data(for: request)
        let response = try JSONDecoder().decode(FundSearchResponse.self, from: data)
        let candidates = response.datas ?? []

        let exact = candidates.first { item in
            normalize(item.name) == normalizedQuery || normalize(item.name).contains(normalizedQuery) || normalizedQuery.contains(normalize(item.name))
        }
        let best = exact ?? candidates.first
        guard let best else { return nil }
        return FundSearchMatch(code: best.code, name: best.name)
    }

    private func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "<", with: "")
            .replacingOccurrences(of: ">", with: "")
    }

    private struct FundSearchResponse: Decodable {
        let datas: [FundSearchItem]?

        enum CodingKeys: String, CodingKey {
            case datas = "Datas"
        }
    }

    private struct FundSearchItem: Decodable {
        let code: String
        let name: String

        enum CodingKeys: String, CodingKey {
            case code = "CODE"
            case name = "NAME"
        }
    }
}

final class YangjibaoImporter: @unchecked Sendable {
    private let searchService = FundSearchService()

    func importHoldings(from imageURL: URL) async throws -> PortfolioImportResult {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImportError.imageLoadFailed
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        let lines: [RecognizedLine] = (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return RecognizedLine(
                text: candidate.string.trimmingCharacters(in: .whitespacesAndNewlines),
                x: observation.boundingBox.midX,
                y: observation.boundingBox.midY
            )
        }

        let holdings = try await parse(lines: lines)
        guard !holdings.isEmpty else {
            throw ImportError.noHoldingsParsed
        }
        let holdingsTotal = holdings.reduce(0) { $0 + $1.marketValue }
        let detectedAccountAsset = parseAccountAsset(lines: lines)
        let detectionTolerance = max(1, holdingsTotal * 0.0001)
        let detectedAssetMatchesHoldings = detectedAccountAsset.map {
            abs($0 - holdingsTotal) <= detectionTolerance
        } ?? false

        // 养基宝账户资产就是下方各基金持仓金额的合计。OCR 可能在截图顶部被裁切时，
        // 把第一只基金金额误当成账户资产，因此导入值始终以逐只基金合计为准；
        // 顶部识别值只用于确认本次识别是否完整。
        let accountAsset = holdingsTotal
        let attributes = try? FileManager.default.attributesOfItem(atPath: imageURL.path)
        let capturedAt = attributes?[.creationDate] as? Date ?? Date()
        return PortfolioImportResult(
            accountAsset: accountAsset,
            accountAssetWasDetected: detectedAssetMatchesHoldings,
            capturedAt: capturedAt,
            holdings: holdings
        )
    }

    private func parse(lines: [RecognizedLine]) async throws -> [Holding] {
        var parsed: [(holding: Holding, y: Double)] = []
        var seenCodes = Set<String>()

        for nameLine in candidateNameLines(from: lines) {
            guard let match = try await resolveFundName(nameLine.text),
                  let holding = holding(from: nameLine, lines: lines, match: match),
                  !seenCodes.contains(holding.code) else {
                continue
            }

            seenCodes.insert(holding.code)
            parsed.append((holding, nameLine.y))
        }

        return parsed
            .sorted { $0.y > $1.y }
            .map(\.holding)
    }

    private func holding(from nameLine: RecognizedLine, lines: [RecognizedLine], match: FundSearchMatch) -> Holding? {
        let nextFundNameY = lines
            .filter { line in
                line.y < nameLine.y - 0.02 &&
                isLikelyFundName(line.text)
            }
            .map(\.y)
            .max()
        let marketValueLowerBound = max(
            nameLine.y - 0.27,
            nextFundNameY.map { $0 + 0.015 } ?? 0
        )

        let marketValue = lines
            .filter {
                isMoneyText($0.text) &&
                $0.x < 0.35 &&
                $0.y < nameLine.y &&
                $0.y > marketValueLowerBound
            }
            .sorted {
                let leftDistance = nameLine.y - $0.y
                let rightDistance = nameLine.y - $1.y
                if abs(leftDistance - rightDistance) > 0.004 {
                    return leftDistance < rightDistance
                }
                return $0.x < $1.x
            }
            .compactMap { number(from: $0.text) }
            .first ?? 0

        let holdingProfit = lines
            .filter {
                $0.x > 0.78 &&
                abs($0.y - nameLine.y) < 0.035 &&
                !$0.text.contains("%")
            }
            .compactMap { number(from: $0.text) }
            .first { abs($0) > 10 } ?? 0

        guard marketValue > 0 else { return nil }
        return Holding(
            code: match.code,
            name: match.name,
            marketValue: marketValue,
            holdingProfit: holdingProfit
        )
    }

    private func parseAccountAsset(lines: [RecognizedLine]) -> Double? {
        guard let label = lines
            .filter({ normalized($0.text).contains("账户资产") })
            .max(by: { $0.y < $1.y }) else {
            return nil
        }

        // 账户资产数字通常位于标签正下方。必须以文字标签为锚点，不能仅依赖
        // “左上区域”，否则裁切后的第一只基金金额会被误识别成账户总额。
        return lines
            .filter {
                abs($0.x - label.x) < 0.24 &&
                $0.y <= label.y + 0.015 &&
                $0.y > label.y - 0.16
            }
            .compactMap { number(from: $0.text) }
            .filter { $0 > 1_000 }
            .max()
    }

    private func candidateNameLines(from lines: [RecognizedLine]) -> [RecognizedLine] {
        let candidates = lines
            .filter { line in
                line.x < 0.62 &&
                line.text.count >= 4 &&
                line.y > 0.02 &&
                line.y < 0.98 &&
                isLikelyFundName(line.text)
            }
            .sorted { $0.y > $1.y }

        return candidates.reduce(into: [RecognizedLine]()) { result, line in
            guard !result.contains(where: { abs($0.y - line.y) < 0.018 }) else { return }
            result.append(line)
        }
    }

    private func isLikelyFundName(_ text: String) -> Bool {
        let value = normalized(text)
        let keywords = [
            "混合", "股票", "债券", "货币", "指数", "ETF", "联接", "QDII", "FOF",
            "策略", "智选", "低碳", "成长", "通信", "配置", "精选", "主题", "红利",
            "医药", "消费", "科技", "新能源", "价值", "核心", "行业", "优选", "量化"
        ]
        let excluded = ["账户", "收益", "新增", "上证", "默认", "全部", "黄金", "场内", "基金"]
        return keywords.contains(where: { value.contains($0) }) && !excluded.contains(where: { value == $0 })
    }

    private func resolveFundName(_ rawName: String) async throws -> FundSearchMatch? {
        let query = normalized(rawName)
        return try await searchService.searchBestMatch(for: query)
    }

    private func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    private func number(from text: String) -> Double? {
        ImportValueParser.number(from: text)
    }

    private func isMoneyText(_ text: String) -> Bool {
        text.contains("¥") || text.contains("￥") || text.contains(",")
    }

    enum ImportError: LocalizedError {
        case imageLoadFailed
        case noHoldingsParsed

        var errorDescription: String? {
            switch self {
            case .imageLoadFailed:
                "图片读取失败"
            case .noHoldingsParsed:
                "没有识别到养基宝持仓"
            }
        }
    }
}

final class MarketIndexService: @unchecked Sendable {
    private struct SinaCandle: Decodable {
        let day: String
        let open: String
        let high: String
        let low: String
        let close: String
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchShanghaiComposite() async throws -> MarketIndexQuote? {
        try await fetchTencentQuote(symbol: "sh000001", name: "上证指数")
    }

    func fetchShanghaiOverview() async -> MarketIndexOverview {
        async let quoteTask: MarketIndexQuote? = (try? await fetchShanghaiComposite()) ?? nil
        async let candleTask: [MarketIndexCandle] = (try? await fetchShanghaiCandles()) ?? []
        async let flowTask: MarketFundFlow? = try? await fetchMarketFundFlow()

        let quote = await quoteTask
        let candles = await candleTask
        let fundFlow = await flowTask
        let resolvedQuote: MarketIndexQuote?
        if let quote {
            resolvedQuote = quote
        } else if candles.count >= 2,
                  let latest = candles.last {
            let previousClose = candles[candles.count - 2].close
            let change = latest.close - previousClose
            resolvedQuote = MarketIndexQuote(
                name: "上证指数",
                price: latest.close,
                change: change,
                changePercent: previousClose == 0 ? 0 : change / previousClose * 100,
                updatedAt: latest.date
            )
        } else {
            resolvedQuote = nil
        }
        return MarketIndexOverview(quote: resolvedQuote, candles: candles, fundFlow: fundFlow)
    }

    private func fetchShanghaiCandles() async throws -> [MarketIndexCandle] {
        guard let url = URL(string: "https://quotes.sina.cn/cn/api/json_v2.php/CN_MarketDataService.getKLineData?symbol=sh000001&scale=240&ma=no&datalen=120") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://finance.sina.com.cn/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let rows = try JSONDecoder().decode([SinaCandle].self, from: data)
        return rows.compactMap { row in
            guard let open = Double(row.open),
                  let close = Double(row.close),
                  let high = Double(row.high),
                  let low = Double(row.low) else { return nil }
            return MarketIndexCandle(
                date: row.day,
                open: open,
                close: close,
                high: high,
                low: low
            )
        }
    }

    private func fetchMarketFundFlow() async throws -> MarketFundFlow {
        async let flowData = fetchSinaMoneyFlowPayload(id: 3)
        async let timestampData = fetchSinaMoneyFlowPayload(id: 2)
        let (flowPayload, timestampPayload) = try await (flowData, timestampData)
        guard let parsed = MarketFundFlowParser.parseFlow(from: flowPayload) else {
            throw URLError(.cannotParseResponse)
        }
        return MarketFundFlow(
            marketNetInflow: parsed.marketNetInflow,
            shanghaiNetInflow: parsed.shanghaiNetInflow,
            shenzhenNetInflow: parsed.shenzhenNetInflow,
            source: "新浪 Level-1",
            updatedAt: MarketFundFlowParser.parseTimestamp(from: timestampPayload) ?? Date()
        )
    }

    private func fetchSinaMoneyFlowPayload(id: Int) async throws -> Data {
        guard let url = URL(
            string: "https://vip.stock.finance.sina.com.cn/quotes_service/api/json_v2.php/" +
                "MoneyFlow.ssi_get_extend?id=\(id)"
        ) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://finance.sina.com.cn/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private func fetchTencentQuote(symbol: String, name: String) async throws -> MarketIndexQuote? {
        guard let url = URL(string: "https://qt.gtimg.cn/q=\(symbol)") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        let (data, _) = try await session.data(for: request)
        guard let payload = String(data: data, encoding: .isoLatin1),
              let firstQuote = payload.firstIndex(of: "\""),
              let lastQuote = payload.lastIndex(of: "\""),
              firstQuote < lastQuote else {
            return nil
        }

        let raw = String(payload[payload.index(after: firstQuote)..<lastQuote])
        let fields = raw.components(separatedBy: "~")
        guard fields.count > 32,
              let price = Double(fields[3]),
              let change = Double(fields[31]),
              let changePercent = Double(fields[32]) else {
            return nil
        }

        return MarketIndexQuote(
            name: name,
            price: price,
            change: change,
            changePercent: changePercent,
            updatedAt: fields[30]
        )
    }
}

final class MainlineETFService: @unchecked Sendable {
    private struct Quote: Sendable {
        let code: String
        let name: String
        let price: Double
        let previousClose: Double
        let todayReturn: Double
        let amountWan: Double
        let timestamp: String
    }

    private struct History: Sendable {
        let dates: [String]
        let closes: [Double]
        let volumes: [Double]

        var fiveDayReturn: Double {
            returnValue(sessions: 5)
        }

        var twentyDayReturn: Double {
            returnValue(sessions: 20)
        }

        var movingAverage5: Double {
            average(Array(closes.suffix(5)))
        }

        var movingAverage20: Double {
            average(Array(closes.suffix(20)))
        }

        var volatility20: Double {
            let values = Array(closes.suffix(21))
            guard values.count >= 3 else { return 0 }
            let returns = zip(values.dropFirst(), values).compactMap { current, previous -> Double? in
                guard previous > 0 else { return nil }
                return (current / previous - 1) * 100
            }
            guard !returns.isEmpty else { return 0 }
            let mean = returns.reduce(0, +) / Double(returns.count)
            let variance = returns.reduce(0) { $0 + pow($1 - mean, 2) } / Double(returns.count)
            return sqrt(variance)
        }

        private func returnValue(sessions: Int) -> Double {
            guard closes.count > sessions,
                  let latest = closes.last else { return 0 }
            let base = closes[closes.count - sessions - 1]
            guard base > 0 else { return 0 }
            return (latest / base - 1) * 100
        }

        private func average(_ values: [Double]) -> Double {
            guard !values.isEmpty else { return 0 }
            return values.reduce(0, +) / Double(values.count)
        }
    }

    private struct BoardSignal: Sendable {
        let code: String
        let name: String
        let change: Double
        let todayMainNet: Double
        let todayMainPercent: Double
        let fiveDayMainNet: Double?
        let fiveDayMainPercent: Double?
        let upCount: Int
        let downCount: Int

        var breadth: Double? {
            let total = upCount + downCount
            guard total > 0 else { return nil }
            return Double(upCount) / Double(total) * 100
        }
    }

    private struct RawCandidate: Sendable {
        let universe: ETFResearchItem
        let quote: Quote
        let history: History
        let board: BoardSignal?
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetch() async throws -> MainlineRecommendationSnapshot {
        let quotes = try await fetchQuotes()
        var histories: [String: History] = [:]
        for chunk in universe.chunked(into: 6) {
            let partial = await withTaskGroup(of: (String, History?).self) { group in
                for item in chunk {
                    group.addTask { [session] in
                        let history = try? await Self.fetchHistory(code: item.code, session: session)
                        return (item.code, history)
                    }
                }
                var values: [String: History] = [:]
                for await (code, history) in group {
                    if let history {
                        values[code] = history
                    }
                }
                return values
            }
            histories.merge(partial) { _, new in new }
            try? await Task.sleep(for: .milliseconds(120))
        }

        let boardSignals = await fetchBoardSignals()
        let rawCandidates = universe.compactMap { item -> RawCandidate? in
            guard let quote = quotes[item.code],
                  let history = histories[item.code],
                  history.closes.count >= 21 else { return nil }
            return RawCandidate(
                universe: item,
                quote: quote,
                history: history,
                board: bestBoardMatch(aliases: item.boardAliases, signals: boardSignals)
            )
        }
        guard rawCandidates.count >= 10 else {
            throw ServiceError.insufficientData(rawCandidates.count)
        }

        let todayValues = rawCandidates.map(\.quote.todayReturn)
        let fiveDayValues = rawCandidates.map(\.history.fiveDayReturn)
        let twentyDayValues = rawCandidates.map(\.history.twentyDayReturn)
        let liquidityValues = rawCandidates.map { log10(max($0.quote.amountWan, 1)) }
        let positiveBoardFlows = rawCandidates.compactMap { $0.board?.todayMainNet }
        let hasBoardSignals = boardSignals.count >= 10

        let ranked = rawCandidates.map { candidate -> MainlineETFRecommendation in
            let todayStrength = percentile(candidate.quote.todayReturn, in: todayValues) * 20
            let trendStrength =
                percentile(candidate.history.fiveDayReturn, in: fiveDayValues) * 12 +
                percentile(candidate.history.twentyDayReturn, in: twentyDayValues) * 13
            let alignment = candidate.quote.price >= candidate.history.movingAverage5 &&
                candidate.history.movingAverage5 >= candidate.history.movingAverage20 ? 5.0 :
                (candidate.quote.price >= candidate.history.movingAverage20 ? 3.0 : 0.0)
            let persistence =
                (candidate.quote.todayReturn > 0 ? 5.0 : 0.0) +
                (candidate.history.fiveDayReturn > 0 ? 5.0 : 0.0) +
                (candidate.history.twentyDayReturn > 0 ? 5.0 : 0.0)
            let liquidity = percentile(log10(max(candidate.quote.amountWan, 1)), in: liquidityValues) * 15
            let boardScore: Double
            if hasBoardSignals, let flow = candidate.board?.todayMainNet, !positiveBoardFlows.isEmpty {
                boardScore = percentile(flow, in: positiveBoardFlows) * 10
            } else {
                boardScore = 5
            }
            var riskScore = 10.0
            if candidate.history.fiveDayReturn > 12 { riskScore -= 2 }
            if candidate.history.twentyDayReturn > 25 { riskScore -= 2 }
            if candidate.quote.todayReturn > 5 { riskScore -= 2 }
            if candidate.history.volatility20 > 3 { riskScore -= 2 }
            if candidate.quote.price < candidate.history.movingAverage20 { riskScore -= 2 }
            riskScore = max(0, riskScore)

            let total = min(100, max(
                0,
                todayStrength + trendStrength + alignment + persistence + liquidity + boardScore + riskScore
            ))
            let reasons = recommendationReasons(candidate)
            return MainlineETFRecommendation(
                rank: 0,
                code: candidate.quote.code,
                name: candidate.quote.name,
                theme: candidate.universe.theme,
                score: rounded(total, digits: 1),
                price: candidate.quote.price,
                todayReturn: candidate.quote.todayReturn,
                fiveDayReturn: candidate.history.fiveDayReturn,
                twentyDayReturn: candidate.history.twentyDayReturn,
                amountWan: candidate.quote.amountWan,
                matchedBoard: candidate.board?.name,
                boardChange: candidate.board?.change,
                boardFlowYi: candidate.board.map { $0.todayMainNet / 100_000_000 },
                boardBreadth: candidate.board?.breadth,
                reasons: reasons,
                risk: recommendationRisk(candidate),
                invalidation: RecommendationRules.invalidationDescription,
                recentCloses: Array(candidate.history.closes.suffix(20))
            )
        }
        .sorted {
            if abs($0.score - $1.score) > 0.001 { return $0.score > $1.score }
            return $0.amountWan > $1.amountWan
        }
        .prefix(10)
        .enumerated()
        .map { index, item in
            MainlineETFRecommendation(
                rank: index + 1,
                code: item.code,
                name: item.name,
                theme: item.theme,
                score: item.score,
                price: item.price,
                todayReturn: item.todayReturn,
                fiveDayReturn: item.fiveDayReturn,
                twentyDayReturn: item.twentyDayReturn,
                amountWan: item.amountWan,
                matchedBoard: item.matchedBoard,
                boardChange: item.boardChange,
                boardFlowYi: item.boardFlowYi,
                boardBreadth: item.boardBreadth,
                reasons: item.reasons,
                risk: item.risk,
                invalidation: item.invalidation,
                recentCloses: item.recentCloses
            )
        }

        let latestTimestamp = quotes.values.map(\.timestamp).sorted().last ?? ""
        let marketDate = latestTimestamp.filter(\.isNumber).prefix(8)
        return MainlineRecommendationSnapshot(
            updatedAt: Date(),
            marketDate: marketDate.count == 8 ? String(marketDate) : Self.dateFormatter.string(from: Date()),
            universeCount: rawCandidates.count,
            sourceStatus: hasBoardSignals ? "腾讯行情与K线 · 东财板块交叉验证" : "腾讯行情与K线 · 板块资金暂不可用",
            candidates: Array(ranked),
            benchmarkCode: "000300",
            benchmarkName: "沪深300",
            benchmarkPrice: quotes["000300"]?.price
        )
    }

    func evaluate(
        snapshots: [MainlineRecommendationSnapshot]
    ) async throws -> RecommendationPerformanceSnapshot {
        guard !snapshots.isEmpty else {
            return RecommendationPerformanceSnapshot(
                updatedAt: Date(),
                benchmarkName: "沪深300",
                evaluations: []
            )
        }

        let candidateCodes = Set(snapshots.flatMap { $0.candidates.map(\.code) })
        let requestedCodes = Array(candidateCodes.union(["000300"])).sorted()
        var histories: [String: History] = [:]
        for chunk in requestedCodes.chunked(into: 6) {
            let partial = await withTaskGroup(of: (String, History?).self) { group in
                for code in chunk {
                    group.addTask { [session] in
                        let history = try? await Self.fetchHistory(code: code, days: 260, session: session)
                        return (code, history)
                    }
                }
                var values: [String: History] = [:]
                for await (code, history) in group {
                    if let history {
                        values[code] = history
                    }
                }
                return values
            }
            histories.merge(partial) { _, new in new }
            try? await Task.sleep(for: .milliseconds(100))
        }

        guard let benchmarkHistory = histories["000300"] else {
            throw ServiceError.invalidResponse
        }

        let horizons = [1, 3, 5, 10, 20]
        var evaluations: [RecommendationEvaluation] = []
        for snapshot in snapshots {
            let signalDate = snapshot.marketDate.filter(\.isNumber)
            guard signalDate.count == 8 else { continue }
            let benchmarkBase =
                snapshot.benchmarkPrice ??
                Self.close(onOrBefore: signalDate, history: benchmarkHistory)
            guard let benchmarkBase, benchmarkBase > 0 else { continue }

            for candidate in snapshot.candidates {
                guard let history = histories[candidate.code],
                      candidate.price > 0 else { continue }
                let postIndices = RecommendationRules.subsequentSessionIndices(
                    signalDate: signalDate,
                    dates: history.dates
                )
                for horizon in horizons {
                    guard postIndices.count >= horizon else { continue }
                    let targetIndex = postIndices[horizon - 1]
                    let targetDate = history.dates[targetIndex]
                    guard let benchmarkTarget = Self.close(onOrAfter: targetDate, history: benchmarkHistory),
                          benchmarkTarget > 0 else { continue }

                    let returnPercent = (history.closes[targetIndex] / candidate.price - 1) * 100
                    let benchmarkReturn = (benchmarkTarget / benchmarkBase - 1) * 100
                    let windowIndices = Array(postIndices.prefix(horizon))
                    evaluations.append(
                        RecommendationEvaluation(
                            marketDate: signalDate,
                            code: candidate.code,
                            name: candidate.name,
                            theme: candidate.theme,
                            rank: candidate.rank,
                            horizon: horizon,
                            targetDate: targetDate,
                            returnPercent: rounded(returnPercent, digits: 3),
                            benchmarkReturnPercent: rounded(benchmarkReturn, digits: 3),
                            excessReturnPercent: rounded(returnPercent - benchmarkReturn, digits: 3),
                            maximumDrawdownPercent: rounded(
                                RecommendationRules.maximumDrawdown(
                                    basePrice: candidate.price,
                                    indices: windowIndices,
                                    closes: history.closes
                                ),
                                digits: 3
                            ),
                            priceRuleInvalidated: RecommendationRules.priceRuleInvalidated(
                                indices: windowIndices,
                                closes: history.closes
                            )
                        )
                    )
                }
            }
        }

        return RecommendationPerformanceSnapshot(
            updatedAt: Date(),
            benchmarkName: snapshots.last?.benchmarkName ?? "沪深300",
            evaluations: evaluations.sorted {
                if $0.marketDate != $1.marketDate { return $0.marketDate > $1.marketDate }
                if $0.horizon != $1.horizon { return $0.horizon < $1.horizon }
                return $0.rank < $1.rank
            }
        )
    }

    private static func close(onOrBefore date: String, history: History) -> Double? {
        history.dates.indices.last(where: { history.dates[$0] <= date }).map { history.closes[$0] }
    }

    private static func close(onOrAfter date: String, history: History) -> Double? {
        history.dates.indices.first(where: { history.dates[$0] >= date }).map { history.closes[$0] }
    }

    private func fetchQuotes() async throws -> [String: Quote] {
        let symbols = universe.map { Self.marketPrefix(for: $0.code) + $0.code } + ["sh000300"]
        guard let url = URL(string: "https://qt.gtimg.cn/q=\(symbols.joined(separator: ","))") else {
            throw ServiceError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://gu.qq.com/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let payload = String(data: data, encoding: String.Encoding(rawValue: 0x80000632)) else {
            throw ServiceError.invalidResponse
        }

        var result: [String: Quote] = [:]
        for line in payload.split(separator: ";") {
            guard let firstQuote = line.firstIndex(of: "\""),
                  let lastQuote = line.lastIndex(of: "\""),
                  firstQuote < lastQuote else { continue }
            let raw = line[line.index(after: firstQuote)..<lastQuote]
            let fields = raw.split(separator: "~", omittingEmptySubsequences: false)
            guard fields.count > 37,
                  let price = Double(fields[3]),
                  let previousClose = Double(fields[4]),
                  let changePercent = Double(fields[32]),
                  let amountWan = Double(fields[37]) else { continue }
            let code = String(fields[2])
            result[code] = Quote(
                code: code,
                name: String(fields[1]),
                price: price,
                previousClose: previousClose,
                todayReturn: changePercent,
                amountWan: amountWan,
                timestamp: String(fields[30])
            )
        }
        return result
    }

    private static func fetchHistory(code: String, days: Int = 45, session: URLSession) async throws -> History {
        let symbol = marketPrefix(for: code) + code
        guard let url = URL(string: "https://web.ifzq.gtimg.cn/appstock/app/fqkline/get?param=\(symbol),day,,,\(days),qfq") else {
            throw ServiceError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://gu.qq.com/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataNode = root["data"] as? [String: Any],
              let symbolNode = dataNode[symbol] as? [String: Any],
              let rows = (symbolNode["qfqday"] ?? symbolNode["day"]) as? [[Any]] else {
            throw ServiceError.invalidResponse
        }
        let values = rows.compactMap { row -> (String, Double, Double)? in
            guard row.count > 5,
                  let rawDate = row[0] as? String,
                  let close = doubleValue(row[2]),
                  let volume = doubleValue(row[5]),
                  close > 0 else { return nil }
            let date = rawDate.filter(\.isNumber)
            guard date.count == 8 else { return nil }
            return (date, close, volume)
        }
        guard values.count >= 21 else { throw ServiceError.invalidResponse }
        return History(
            dates: values.map(\.0),
            closes: values.map(\.1),
            volumes: values.map(\.2)
        )
    }

    private func fetchBoardSignals() async -> [BoardSignal] {
        do {
            let today = try await fetchBoardPage(
                sortField: "f62",
                fields: ["f12", "f14", "f3", "f62", "f184", "f104", "f105"]
            )
            try? await Task.sleep(for: .milliseconds(1_100))
            let fiveDay = try await fetchBoardPage(
                sortField: "f164",
                fields: ["f12", "f14", "f109", "f164", "f165"]
            )
            let fiveDayByCode = Dictionary(uniqueKeysWithValues: fiveDay.compactMap { row -> (String, [String: Any])? in
                guard let code = Self.stringValue(row["f12"]) else { return nil }
                return (code, row)
            })
            return today.compactMap { row in
                guard let code = Self.stringValue(row["f12"]),
                      let name = Self.stringValue(row["f14"]) else { return nil }
                let five = fiveDayByCode[code]
                return BoardSignal(
                    code: code,
                    name: name,
                    change: Self.doubleValue(row["f3"]) ?? 0,
                    todayMainNet: Self.doubleValue(row["f62"]) ?? 0,
                    todayMainPercent: Self.doubleValue(row["f184"]) ?? 0,
                    fiveDayMainNet: Self.doubleValue(five?["f164"]),
                    fiveDayMainPercent: Self.doubleValue(five?["f165"]),
                    upCount: Self.intValue(row["f104"]) ?? 0,
                    downCount: Self.intValue(row["f105"]) ?? 0
                )
            }
        } catch {
            return []
        }
    }

    private func fetchBoardPage(sortField: String, fields: [String]) async throws -> [[String: Any]] {
        var components = URLComponents(string: "https://push2.eastmoney.com/api/qt/clist/get")
        components?.queryItems = [
            URLQueryItem(name: "pn", value: "1"),
            URLQueryItem(name: "pz", value: "200"),
            URLQueryItem(name: "po", value: "1"),
            URLQueryItem(name: "np", value: "1"),
            URLQueryItem(name: "fltt", value: "2"),
            URLQueryItem(name: "invt", value: "2"),
            URLQueryItem(name: "fid", value: sortField),
            URLQueryItem(name: "fs", value: "m:90+t:2"),
            URLQueryItem(name: "fields", value: fields.joined(separator: ","))
        ]
        guard let url = components?.url else { throw ServiceError.invalidResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://quote.eastmoney.com/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataNode = root["data"] as? [String: Any],
              let rows = dataNode["diff"] as? [[String: Any]],
              !rows.isEmpty else {
            throw ServiceError.invalidResponse
        }
        return rows
    }

    private func bestBoardMatch(aliases: [String], signals: [BoardSignal]) -> BoardSignal? {
        let matches = signals.filter { signal in
            aliases.contains { alias in
                signal.name == alias || signal.name.contains(alias) || alias.contains(signal.name)
            }
        }
        return matches.max {
            let lhs = ($0.todayMainNet > 0 ? 1 : 0, $0.change)
            let rhs = ($1.todayMainNet > 0 ? 1 : 0, $1.change)
            return lhs < rhs
        }
    }

    private func recommendationReasons(_ candidate: RawCandidate) -> [String] {
        var values: [String] = []
        if candidate.history.twentyDayReturn > 0 {
            values.append("近20日上涨 \(Self.signedPercent(candidate.history.twentyDayReturn))，中期趋势保持向上")
        } else {
            values.append("20日表现 \(Self.signedPercent(candidate.history.twentyDayReturn))，主要由短期强度进入候选")
        }
        if candidate.quote.price >= candidate.history.movingAverage5 &&
            candidate.history.movingAverage5 >= candidate.history.movingAverage20 {
            values.append("价格位于5日与20日均线上方，趋势结构完整")
        } else if candidate.quote.price >= candidate.history.movingAverage20 {
            values.append("价格仍在20日均线上方，但短期趋势需要继续确认")
        } else {
            values.append("短期反弹尚未站稳20日均线，属于观察型候选")
        }
        if let board = candidate.board {
            let flow = board.todayMainNet / 100_000_000
            values.append("\(board.name)今日\(flow >= 0 ? "净流入" : "净流出") \(Self.signedYi(flow))，上涨广度 \(Self.plainPercent(board.breadth ?? 0))")
        } else {
            values.append("今日成交额 \(Self.amountText(candidate.quote.amountWan))，以ETF价格与成交数据完成评分")
        }
        return Array(values.prefix(3))
    }

    private func recommendationRisk(_ candidate: RawCandidate) -> String {
        if candidate.history.fiveDayReturn > 12 || candidate.history.twentyDayReturn > 25 {
            return "短期涨幅偏大，追高后回撤风险较高"
        }
        if candidate.history.volatility20 > 3 {
            return "近20日波动较高，单日收益可能明显偏离趋势"
        }
        if let board = candidate.board, board.todayMainNet < 0 {
            return "ETF价格走强但对应板块资金为净流出，需要防范背离"
        }
        if candidate.quote.price < candidate.history.movingAverage20 {
            return "仍低于20日均线，当前更接近反弹观察而非趋势确认"
        }
        return "模型基于价格与公开行情，不包含未来收益保证和个人风险承受能力"
    }

    private func percentile(_ value: Double, in values: [Double]) -> Double {
        guard !values.isEmpty else { return 0.5 }
        let lowerOrEqual = values.filter { $0 <= value }.count
        return Double(lowerOrEqual) / Double(values.count)
    }

    private func rounded(_ value: Double, digits: Int) -> Double {
        let factor = pow(10, Double(digits))
        return (value * factor).rounded() / factor
    }

    private static func marketPrefix(for code: String) -> String {
        code.hasPrefix("5") || code == "000300" ? "sh" : "sz"
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }

    private static func signedPercent(_ value: Double) -> String {
        String(format: "%@%.2f%%", value >= 0 ? "+" : "-", abs(value))
    }

    private static func plainPercent(_ value: Double) -> String {
        String(format: "%.0f%%", value)
    }

    private static func signedYi(_ value: Double) -> String {
        String(format: "%@%.2f亿", value >= 0 ? "+" : "-", abs(value))
    }

    private static func amountText(_ amountWan: Double) -> String {
        amountWan >= 10_000
            ? String(format: "%.2f亿", amountWan / 10_000)
            : String(format: "%.0f万", amountWan)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyyMMdd"
        return formatter
    }()

    private let universe = ETFResearchUniverse.mainlineItems

    enum ServiceError: LocalizedError {
        case invalidResponse
        case insufficientData(Int)

        var errorDescription: String? {
            switch self {
            case .invalidResponse:
                "主线行情接口暂未返回有效数据"
            case let .insufficientData(count):
                "仅取得 \(count) 只有效ETF，暂不足以生成TOP10"
            }
        }
    }
}

final class FundEstimateService: @unchecked Sendable {
    private let session: URLSession
    private let calibrationStore = EstimateCalibrationStore()

    init(session: URLSession = .shared) {
        self.session = session
    }

    func accuracyReport(for code: String) -> EstimateAccuracyReport? {
        calibrationStore.accuracyReport(for: code)
    }

    func fetchEstimate(code: String) async throws -> FundEstimate {
        async let official = fetchOfficialResult(code: code)
        async let intraday = fetchIntradayResult(code: code)
        async let modeled = fetchModeledResult(code: code)

        let (officialResult, intradayResult, modeledResult) = await (official, intraday, modeled)
        let officialEstimate = try? officialResult.get()
        let intradayEstimate = try? intradayResult.get()
        let modeledEstimate = try? modeledResult.get()

        if let officialEstimate {
            calibrationStore.recordOfficialOutcome(
                code: code,
                date: String(officialEstimate.gztime.prefix(10)),
                actualPercent: officialEstimate.estimatePercent
            )
        }
        if let officialEstimate, isToday(officialEstimate.gztime) {
            return officialEstimate
        }
        if let modeledEstimate {
            return makeModeledEstimate(modeledEstimate, official: officialEstimate, code: code)
        }
        if let intradayEstimate, isToday(intradayEstimate.gztime) {
            return intradayEstimate
        }
        if let officialEstimate {
            return officialEstimate
        }
        if let intradayEstimate {
            return intradayEstimate
        }
        var failures: [String] = []
        if case let .failure(error) = officialResult {
            failures.append(error.localizedDescription)
        }
        if case let .failure(error) = intradayResult {
            failures.append(error.localizedDescription)
        }
        if case let .failure(error) = modeledResult {
            failures.append(error.localizedDescription)
        }
        if !failures.isEmpty {
            throw FetchError.sourcesUnavailable(Array(Set(failures)).joined(separator: "；"))
        }
        throw FetchError.noCurrentData
    }

    private func fetchOfficialResult(code: String) async -> Result<FundEstimate?, Error> {
        do { return .success(try await fetchOfficialReturn(code: code)) }
        catch { return .failure(error) }
    }

    private func fetchIntradayResult(code: String) async -> Result<FundEstimate?, Error> {
        do { return .success(try await fetchIntradayEstimate(code: code)) }
        catch { return .failure(error) }
    }

    private func fetchModeledResult(code: String) async -> Result<ModeledEstimate?, Error> {
        do { return .success(try await fetchModeledEstimate(code: code)) }
        catch { return .failure(error) }
    }

    enum FetchError: LocalizedError {
        case noCurrentData
        case sourcesUnavailable(String)

        var errorDescription: String? {
            switch self {
            case .noCurrentData:
                "接口未返回今日数据"
            case let .sourcesUnavailable(detail):
                "数据源请求失败：\(detail)"
            }
        }
    }

    private func isToday(_ dateString: String) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        return dateString.hasPrefix(formatter.string(from: Date()))
    }

    private func fetchOfficialReturn(code: String) async throws -> FundEstimate? {
        guard let url = URL(string: "https://fundmobapi.eastmoney.com/FundMNewApi/FundMNFInfo") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://fund.eastmoney.com/", forHTTPHeaderField: "Referer")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = "pageIndex=1&pageSize=10&Sort=&Fcodes=\(code)&SortColumn=&IsShowSE=false&P=F&deviceid=FundNotch&plat=Iphone&product=EFund&version=6.2.8"
        request.httpBody = body.data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            return nil
        }

        let result = try JSONDecoder().decode(OfficialFundResponse.self, from: data)
        guard let item = result.datas?.first,
              let navChangeRate = item.navChangeRate,
              !navChangeRate.isEmpty else {
            return nil
        }

        return FundEstimate(
            fundcode: item.code,
            name: item.name,
            gsz: item.netValue ?? "",
            gszzl: navChangeRate,
            gztime: item.publishDate ?? "",
            source: .official
        )
    }

    private func fetchIntradayEstimate(code: String) async throws -> FundEstimate? {
        let timestamp = Int(Date().timeIntervalSince1970 * 1000)
        guard let url = URL(string: "https://fundgz.1234567.com.cn/js/\(code).js?rt=\(timestamp)") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode),
              let payload = String(data: data, encoding: .utf8),
              let jsonData = FundEstimateService.extractJSONP(payload) else {
            return nil
        }

        return try JSONDecoder().decode(FundEstimate.self, from: jsonData)
    }

    private func fetchModeledEstimate(code: String) async throws -> ModeledEstimate? {
        guard var components = URLComponents(string: "https://fundmobapi.eastmoney.com/FundMNewApi/FundMNInverstPosition") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "FCODE", value: code),
            URLQueryItem(name: "deviceid", value: "FundNotch"),
            URLQueryItem(name: "plat", value: "Iphone"),
            URLQueryItem(name: "product", value: "EFund"),
            URLQueryItem(name: "version", value: "6.2.8")
        ]
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("https://fund.eastmoney.com/", forHTTPHeaderField: "Referer")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            return nil
        }

        let result = try JSONDecoder().decode(FundHoldingsResponse.self, from: data)
        let disclosed = result.datas?.stocks ?? []
        let holdings = disclosed.compactMap { item -> ModeledHolding? in
            let trimmedName = item.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let weight = Double(item.weight),
                  weight > 0,
                  let symbol = quoteSymbol(code: item.code, exchange: item.exchange) else {
                return nil
            }
            return ModeledHolding(
                name: (trimmedName?.isEmpty == false ? trimmedName : nil) ?? item.code,
                symbol: symbol,
                weight: weight
            )
        }
        guard holdings.count >= 3 else { return nil }

        let symbols = holdings.map(\.symbol)
        guard let quoteURL = URL(string: "https://qt.gtimg.cn/q=\(symbols.joined(separator: ","))") else {
            return nil
        }
        var quoteRequest = URLRequest(url: quoteURL)
        quoteRequest.timeoutInterval = 8
        quoteRequest.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        quoteRequest.setValue("https://gu.qq.com/", forHTTPHeaderField: "Referer")

        let (quoteData, quoteResponse) = try await session.data(for: quoteRequest)
        guard let quoteHTTPResponse = quoteResponse as? HTTPURLResponse,
              (200..<300).contains(quoteHTTPResponse.statusCode) else {
            return nil
        }

        let returns = parseQuoteReturns(quoteData)
        let quoted = holdings.compactMap { holding -> (holding: ModeledHolding, change: Double)? in
            guard let change = returns[holding.symbol] else { return nil }
            return (holding, change)
        }
        let coveredWeight = quoted.reduce(0) { $0 + $1.holding.weight }
        guard quoted.count >= 3, coveredWeight >= 20 else { return nil }

        // 将有实时行情的已披露持仓归一化。基金季报通常只披露前十大，
        // 归一化相当于假设未披露仓位延续已披露部分的整体风格。
        let weightedChange = quoted.reduce(0) { $0 + $1.holding.weight * $1.change }
        let estimatePercent = weightedChange / coveredWeight
        let drivers = quoted
            .map { quote in
                FundDriver(
                    name: quote.holding.name,
                    symbol: quote.holding.symbol,
                    weight: quote.holding.weight,
                    changePercent: quote.change,
                    contributionPercent: quote.holding.weight * quote.change / coveredWeight
                )
            }
            .sorted { abs($0.contributionPercent) > abs($1.contributionPercent) }
        return ModeledEstimate(
            estimatePercent: estimatePercent,
            coverage: coveredWeight,
            quotedHoldings: quoted.count,
            disclosedHoldings: holdings.count,
            drivers: Array(drivers.prefix(5))
        )
    }

    private func makeModeledEstimate(
        _ modeled: ModeledEstimate,
        official: FundEstimate?,
        code: String
    ) -> FundEstimate {
        let calibration = calibrationStore.calibration(for: code)
        let adjustedPercent = modeled.estimatePercent + calibration.adjustment
        let baseNAV = official.flatMap { Double($0.gsz) }
        let modeledNAV = baseNAV.map { $0 * (1 + adjustedPercent / 100) }
        let timestamp = Self.shanghaiTimestampFormatter.string(from: Date())
        calibrationStore.recordModeledObservation(
            code: code,
            date: String(timestamp.prefix(10)),
            rawPercent: modeled.estimatePercent,
            coverage: modeled.coverage,
            capturedAt: Date()
        )
        return FundEstimate(
            fundcode: code,
            name: official?.name ?? "",
            gsz: modeledNAV.map { String(format: "%.4f", $0) } ?? "",
            gszzl: String(format: "%.4f", adjustedPercent),
            gztime: timestamp,
            source: .modeled,
            holdingsCoverage: modeled.coverage,
            quotedHoldings: modeled.quotedHoldings,
            disclosedHoldings: modeled.disclosedHoldings,
            rawEstimatePercent: modeled.estimatePercent,
            calibrationAdjustment: calibration.adjustment,
            calibrationSamples: calibration.sampleCount,
            drivers: modeled.drivers
        )
    }

    private func quoteSymbol(code: String, exchange: String?) -> String? {
        switch exchange {
        case "1":
            return "sh\(code)"
        case "2":
            return "sz\(code)"
        case "5":
            return "hk\(code)"
        default:
            if code.count == 5 { return "hk\(code)" }
            if code.hasPrefix("6") { return "sh\(code)" }
            if code.count == 6 { return "sz\(code)" }
            return nil
        }
    }

    private func parseQuoteReturns(_ data: Data) -> [String: Double] {
        guard let payload = String(data: data, encoding: .isoLatin1) else {
            return [:]
        }
        let today = Self.shanghaiQuoteDateFormatter.string(from: Date())
        var returns: [String: Double] = [:]

        for line in payload.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "="),
                  line.hasPrefix("v_") else {
                continue
            }
            let symbolStart = line.index(line.startIndex, offsetBy: 2)
            let symbol = String(line[symbolStart..<equals])
            guard let firstQuote = line.firstIndex(of: "\""),
                  let lastQuote = line.lastIndex(of: "\""),
                  firstQuote < lastQuote else {
                continue
            }
            let raw = line[line.index(after: firstQuote)..<lastQuote]
            let fields = raw.split(separator: "~", omittingEmptySubsequences: false)
            let quoteDateDigits = fields.count > 30 ? fields[30].filter(\.isNumber) : ""
            guard fields.count > 32,
                  quoteDateDigits.hasPrefix(today),
                  let changePercent = Double(fields[32]) else {
                continue
            }
            returns[symbol] = changePercent
        }
        return returns
    }

    private static let shanghaiTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    private static let shanghaiQuoteDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyyMMdd"
        return formatter
    }()

    private struct ModeledEstimate: Sendable {
        let estimatePercent: Double
        let coverage: Double
        let quotedHoldings: Int
        let disclosedHoldings: Int
        let drivers: [FundDriver]
    }

    private struct ModeledHolding: Sendable {
        let name: String
        let symbol: String
        let weight: Double
    }

    private struct FundHoldingsResponse: Decodable {
        let datas: FundHoldingsPayload?

        enum CodingKeys: String, CodingKey {
            case datas = "Datas"
        }
    }

    private struct FundHoldingsPayload: Decodable {
        let stocks: [FundHoldingItem]?

        enum CodingKeys: String, CodingKey {
            case stocks = "fundStocks"
        }
    }

    private struct FundHoldingItem: Decodable {
        let code: String
        let name: String?
        let weight: String
        let exchange: String?

        enum CodingKeys: String, CodingKey {
            case code = "GPDM"
            case name = "GPJC"
            case weight = "JZBL"
            case exchange = "TEXCH"
        }
    }

    private struct OfficialFundResponse: Decodable {
        let datas: [OfficialFundItem]?

        enum CodingKeys: String, CodingKey {
            case datas = "Datas"
        }
    }

    private struct OfficialFundItem: Decodable {
        let code: String
        let name: String
        let publishDate: String?
        let netValue: String?
        let navChangeRate: String?

        enum CodingKeys: String, CodingKey {
            case code = "FCODE"
            case name = "SHORTNAME"
            case publishDate = "PDATE"
            case netValue = "NAV"
            case navChangeRate = "NAVCHGRT"
        }
    }

    private static func extractJSONP(_ payload: String) -> Data? {
        guard let start = payload.firstIndex(of: "("),
              let end = payload.lastIndex(of: ")"),
              start < end else {
            return nil
        }
        let json = payload[payload.index(after: start)..<end]
        return String(json).data(using: .utf8)
    }
}

final class EstimateCalibrationStore: @unchecked Sendable {
    struct Calibration: Sendable {
        let adjustment: Double
        let sampleCount: Int
    }

    private struct StoredState: Codable {
        var funds: [String: FundCalibration] = [:]
    }

    private struct FundCalibration: Codable {
        var observations: [String: ModeledObservation] = [:]
        var samples: [AccuracySample] = []
    }

    private struct ModeledObservation: Codable {
        let date: String
        let rawPercent: Double
        let coverage: Double
        let capturedAt: Date
    }

    private struct AccuracySample: Codable {
        let date: String
        let rawPercent: Double
        let actualPercent: Double
        let error: Double
        let coverage: Double
    }

    private let lock = NSLock()
    private var state: StoredState

    init() {
        state = Self.loadState()
    }

    func recordModeledObservation(
        code: String,
        date: String,
        rawPercent: Double,
        coverage: Double,
        capturedAt: Date
    ) {
        guard date.count == 10, rawPercent.isFinite, coverage.isFinite else { return }
        lock.lock()
        defer { lock.unlock() }

        var fund = state.funds[code] ?? FundCalibration()
        fund.observations[date] = ModeledObservation(
            date: date,
            rawPercent: rawPercent,
            coverage: coverage,
            capturedAt: capturedAt
        )
        let retainedDates = Set(fund.observations.keys.sorted().suffix(8))
        fund.observations = fund.observations.filter { retainedDates.contains($0.key) }
        state.funds[code] = fund
        saveLocked()
    }

    func recordOfficialOutcome(code: String, date: String, actualPercent: Double) {
        guard date.count == 10, actualPercent.isFinite else { return }
        lock.lock()
        defer { lock.unlock() }

        guard var fund = state.funds[code],
              !fund.samples.contains(where: { $0.date == date }),
              let observation = fund.observations.removeValue(forKey: date) else {
            return
        }

        // 单日极端误差不应直接主导后续估值，因此样本误差限制在 ±5 个百分点。
        let boundedError = EstimateCalibrationRules.boundedError(
            actualPercent: actualPercent,
            rawPercent: observation.rawPercent
        )
        fund.samples.append(
            AccuracySample(
                date: date,
                rawPercent: observation.rawPercent,
                actualPercent: actualPercent,
                error: boundedError,
                coverage: observation.coverage
            )
        )
        fund.samples = Array(fund.samples.sorted { $0.date < $1.date }.suffix(20))
        state.funds[code] = fund
        saveLocked()
    }

    func calibration(for code: String) -> Calibration {
        lock.lock()
        defer { lock.unlock() }

        guard let fund = state.funds[code], !fund.samples.isEmpty else {
            return Calibration(adjustment: 0, sampleCount: 0)
        }
        let recent = Array(fund.samples.suffix(10))
        return Calibration(
            adjustment: EstimateCalibrationRules.adjustment(errors: recent.map(\.error)),
            sampleCount: recent.count
        )
    }

    func accuracyReport(for code: String) -> EstimateAccuracyReport? {
        lock.lock()
        defer { lock.unlock() }

        guard let samples = state.funds[code]?.samples, !samples.isEmpty else {
            return nil
        }
        return EstimateAccuracyReport(
            samples: samples.map { sample in
                EstimateAccuracySample(
                    date: sample.date,
                    modeledPercent: sample.rawPercent,
                    actualPercent: sample.actualPercent,
                    error: sample.error
                )
            }
        )
    }

    private func saveLocked() {
        guard let url = Self.storageURL() else { return }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(state)
            try data.write(to: url, options: .atomic)
        } catch {
            // 校准是增强能力；写入失败不应影响基金估值主链路。
        }
    }

    private static func loadState() -> StoredState {
        guard let url = storageURL(),
              let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode(StoredState.self, from: data) else {
            return StoredState()
        }
        return stored
    }

    private static func storageURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("FundNotch", isDirectory: true)
            .appendingPathComponent("estimate-calibration.json")
    }
}

@MainActor
final class NotchHoverController {
    private let model: PortfolioModel
    private let panel: NSPanel
    private var timer: Timer?
    private var lastHotZoneHit = Date.distantPast
    private var isTransitioning = false
    private let panelWidth: CGFloat = 560
    private let visiblePanelHeight: CGFloat = 246
    private let topOvershoot: CGFloat = 16
    private let collapsedWidth: CGFloat = 180
    private let collapsedVisibleHeight: CGFloat = 40
    private let contentAnimationDurationIn: CFTimeInterval = 0.28
    private let contentAnimationDurationOut: CFTimeInterval = 0.18

    init(model: PortfolioModel, onOpenClient: @escaping () -> Void = {}) {
        self.model = model
        self.panel = NotchHoverController.makePanel(model: model, onOpenClient: onOpenClient)
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    func showNow() {
        guard let screen = screenContainingMouse() ?? NSScreen.main else { return }
        show(on: screen)
    }

    private func tick() {
        guard let screen = screenContainingMouse() ?? NSScreen.main else { return }
        let mouse = NSEvent.mouseLocation
        let frame = screen.frame
        let hotZoneWidth: CGFloat = min(360, frame.width * 0.28)
        let hotZone = CGRect(
            x: frame.midX - hotZoneWidth / 2,
            y: frame.maxY - 8,
            width: hotZoneWidth,
            height: 10
        )

        if hotZone.contains(mouse) {
            lastHotZoneHit = Date()
            show(on: screen)
            return
        }

        let shouldStayOpen = panel.frame.contains(mouse) || isTransitioning
        if !shouldStayOpen {
            hide()
        }
    }

    private func show(on screen: NSScreen) {
        let targetFrame = expandedFrame(on: screen)

        if !panel.isVisible {
            isTransitioning = true
            prepareContentLayer()
            panel.setFrame(targetFrame, display: true)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            animateRevealMask(expanding: true) { [weak self] in
                guard let self else { return }
                self.panel.alphaValue = 1
                self.setRevealMask(expanded: true)
                self.isTransitioning = false
            }
        } else if !isTransitioning {
            panel.setFrame(targetFrame, display: true)
            setRevealMask(expanded: true)
            panel.alphaValue = 1
        }
    }

    private func hide() {
        guard panel.isVisible, !isTransitioning else { return }
        isTransitioning = true
        prepareContentLayer()
        animateRevealMask(expanding: false) { [weak self] in
            guard let self else { return }
            self.panel.orderOut(nil)
            self.panel.contentView?.layer?.mask = nil
            self.isTransitioning = false
        }
    }

    private func screenContainingMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
    }

    private func screenContainingPanel() -> NSScreen? {
        let panelCenter = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        return NSScreen.screens.first { $0.frame.contains(panelCenter) }
    }

    private func expandedFrame(on screen: NSScreen) -> CGRect {
        let panelHeight = visiblePanelHeight + topOvershoot
        return CGRect(
            x: screen.frame.midX - panelWidth / 2,
            y: screen.frame.maxY - visiblePanelHeight,
            width: panelWidth,
            height: panelHeight
        )
    }

    private func prepareContentLayer() {
        guard let contentView = panel.contentView else { return }
        contentView.wantsLayer = true
        contentView.layer?.masksToBounds = false
        contentView.layer?.backgroundColor = NSColor.clear.cgColor
        contentView.layer?.isOpaque = false
    }

    private func setRevealMask(expanded: Bool) {
        guard let layer = panel.contentView?.layer,
              let bounds = panel.contentView?.bounds else { return }
        let mask = revealMaskLayer(for: bounds, expanded: expanded)
        layer.mask = mask
    }

    private func revealMaskLayer(for bounds: CGRect, expanded: Bool) -> CAShapeLayer {
        let mask = CAShapeLayer()
        mask.frame = bounds
        mask.path = revealPath(in: bounds, expanded: expanded).cgPath
        return mask
    }

    private func revealPath(in bounds: CGRect, expanded: Bool) -> NSBezierPath {
        if expanded {
            let topHiddenCompensation = max(0, FundNotchMetrics.outerCornerRadius - topOvershoot)
            let expandedRect = CGRect(
                x: bounds.minX,
                y: bounds.minY,
                width: bounds.width,
                height: bounds.height + topHiddenCompensation
            )
            return NSBezierPath(
                roundedRect: expandedRect,
                xRadius: FundNotchMetrics.outerCornerRadius,
                yRadius: FundNotchMetrics.outerCornerRadius
            )
        }

        let collapsedHeight = collapsedVisibleHeight + topOvershoot
        let collapsedRect = CGRect(
            x: bounds.midX - collapsedWidth / 2,
            y: bounds.minY,
            width: collapsedWidth,
            height: collapsedHeight
        )
        return NSBezierPath(roundedRect: collapsedRect, xRadius: collapsedHeight / 2, yRadius: collapsedHeight / 2)
    }

    private func animateRevealMask(expanding: Bool, completion: @escaping () -> Void) {
        guard let layer = panel.contentView?.layer,
              let bounds = panel.contentView?.bounds else {
            completion()
            return
        }

        layer.removeAllAnimations()
        let mask = revealMaskLayer(for: bounds, expanded: expanding)
        layer.mask = mask

        let collapsedPath = revealPath(in: bounds, expanded: false).cgPath
        let expandedPath = revealPath(in: bounds, expanded: true).cgPath
        let fromPath = expanding ? collapsedPath : expandedPath
        let toPath = expanding ? expandedPath : collapsedPath
        let duration = expanding ? contentAnimationDurationIn : contentAnimationDurationOut
        let timing = expanding
            ? CAMediaTimingFunction(controlPoints: 0.18, 0.92, 0.20, 1.0)
            : CAMediaTimingFunction(controlPoints: 0.48, 0.0, 0.82, 0.18)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.path = toPath
        CATransaction.commit()

        let pathAnimation = CABasicAnimation(keyPath: "path")
        pathAnimation.fromValue = fromPath
        pathAnimation.toValue = toPath
        pathAnimation.duration = duration
        pathAnimation.timingFunction = timing

        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        mask.add(pathAnimation, forKey: "notchRevealPath")
        CATransaction.commit()
    }

    private static func makePanel(model: PortfolioModel, onOpenClient: @escaping () -> Void) -> NSPanel {
        let panel = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 560, height: 262),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        let hostingView = ClearHostingView(
            rootView: PortfolioPanelView(model: model, onOpenClient: onOpenClient)
        )
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.isOpaque = false
        panel.contentView = hostingView
        panel.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView?.layer?.isOpaque = false
        return panel
    }
}

final class ClearHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false
        window?.backgroundColor = .clear
        window?.isOpaque = false
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()
    }
}

@MainActor
final class ProfitSignalEffectState: ObservableObject {
    @Published var snapPulseID = 0
    @Published var attachedEdge: ProfitSignalAttachedEdge = .none
}

enum ProfitSignalAttachedEdge {
    case none
    case left
    case right
    case top
    case bottom
}

@MainActor
final class ProfitSignalController {
    private let model: PortfolioModel
    private let effectState = ProfitSignalEffectState()
    private let defaults = UserDefaults.standard
    private let positionKey = "profitSignalFrameOrigin"
    private let panelSize = NSSize(width: 150, height: 66)
    private let snapThreshold: CGFloat = 48
    private let edgeInset: CGFloat = 0
    private var panel: NSPanel?
    private var hoverPanel: NSPanel?
    private var dragOffset: CGPoint?
    var onOpenPanel: (() -> Void)?

    init(model: PortfolioModel) {
        self.model = model
    }

    func setVisible(_ visible: Bool) {
        if visible {
            show()
        } else {
            panel?.orderOut(nil)
            hoverPanel?.orderOut(nil)
        }
    }

    private func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        if !panel.isVisible {
            let frame = initialFrame()
            panel.setFrame(frame, display: true)
            effectState.attachedEdge = attachedEdge(for: frame)
            panel.orderFrontRegardless()
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = false

        let hostingView = ClearHostingView(rootView: ProfitSignalView(
            model: model,
            effectState: effectState,
            onTap: { [weak self] in self?.onOpenPanel?() },
            onHoverChanged: { [weak self] hovering in self?.setHoverVisible(hovering) },
            onDragChanged: { [weak self] in self?.dragChanged() },
            onDragEnded: { [weak self] in self?.dragEnded() }
        ))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.isOpaque = false
        panel.contentView = hostingView
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView?.layer?.isOpaque = false
        return panel
    }

    private func makeHoverPanel() -> NSPanel {
        let hoverPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 138, height: 30),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hoverPanel.level = .floating
        hoverPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hoverPanel.isOpaque = false
        hoverPanel.backgroundColor = .clear
        hoverPanel.hasShadow = false
        hoverPanel.hidesOnDeactivate = false
        hoverPanel.isReleasedWhenClosed = false
        hoverPanel.ignoresMouseEvents = true
        let hostingView = ClearHostingView(rootView: ProfitSignalHoverView(model: model))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.isOpaque = false
        hoverPanel.contentView = hostingView
        hoverPanel.contentView?.wantsLayer = true
        hoverPanel.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
        hoverPanel.contentView?.layer?.isOpaque = false
        return hoverPanel
    }

    private func setHoverVisible(_ visible: Bool) {
        guard panel?.isVisible == true else { return }
        if visible {
            let hoverPanel = hoverPanel ?? makeHoverPanel()
            self.hoverPanel = hoverPanel
            hoverPanel.setFrame(hoverFrame(), display: true)
            hoverPanel.orderFrontRegardless()
        } else {
            hoverPanel?.orderOut(nil)
        }
    }

    private func hoverFrame() -> NSRect {
        guard let frame = panel?.frame else {
            return NSRect(x: 0, y: 0, width: 138, height: 30)
        }
        return NSRect(
            x: frame.midX - 69,
            y: frame.maxY + 6,
            width: 138,
            height: 30
        )
    }

    private func initialFrame() -> NSRect {
        if let saved = defaults.string(forKey: positionKey) {
            let parts = saved.split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 {
                let origin = CGPoint(x: parts[0], y: parts[1])
                return clampedFrame(NSRect(origin: origin, size: panelSize))
            }
        }

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSRect(
            x: visibleFrame.maxX - panelSize.width - edgeInset,
            y: visibleFrame.midY - panelSize.height / 2,
            width: panelSize.width,
            height: panelSize.height
        )
    }

    private func dragChanged() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        if dragOffset == nil {
            dragOffset = CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
            hoverPanel?.orderOut(nil)
            if effectState.attachedEdge != .none {
                effectState.attachedEdge = .none
            }
        }
        guard let dragOffset else { return }
        let nextFrame = NSRect(
            x: mouse.x - dragOffset.x,
            y: mouse.y - dragOffset.y,
            width: panelSize.width,
            height: panelSize.height
        )
        let clamped = clampedFrame(nextFrame)
        panel.setFrameOrigin(clamped.origin)
    }

    private func dragEnded() {
        guard let panel else { return }
        dragOffset = nil
        let clamped = clampedFrame(panel.frame)
        let snapped = snappedFrame(panel.frame)
        effectState.attachedEdge = attachedEdge(for: snapped)
        panel.animator().setFrame(snapped, display: true)
        saveFrame(snapped)
        if abs(snapped.origin.x - clamped.origin.x) > 0.5 || abs(snapped.origin.y - clamped.origin.y) > 0.5 {
            effectState.snapPulseID += 1
        }
        if hoverPanel?.isVisible == true {
            hoverPanel?.setFrame(hoverFrame(), display: true)
        }
    }

    private func snappedFrame(_ frame: NSRect) -> NSRect {
        let screen = screen(containing: frame) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.frame ?? frame
        let distances = [
            abs(frame.minX - visible.minX),
            abs(visible.maxX - frame.maxX),
            abs(visible.maxY - frame.maxY),
            abs(frame.minY - visible.minY)
        ]
        guard let nearestDistance = distances.min(), nearestDistance <= snapThreshold else {
            return clampedFrame(frame)
        }
        let nearest = distances.enumerated().min(by: { $0.element < $1.element })?.offset ?? 1
        var next = frame
        switch nearest {
        case 0:
            next.origin.x = visible.minX + edgeInset
        case 1:
            next.origin.x = visible.maxX - panelSize.width - edgeInset
        case 2:
            next.origin.y = visible.maxY - panelSize.height - edgeInset
        default:
            next.origin.y = visible.minY + edgeInset
        }
        return clampedFrame(next)
    }

    private func clampedFrame(_ frame: NSRect) -> NSRect {
        let screen = screen(containing: frame) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.frame ?? frame
        return NSRect(
            x: min(max(frame.origin.x, visible.minX + edgeInset), visible.maxX - panelSize.width - edgeInset),
            y: min(max(frame.origin.y, visible.minY + edgeInset), visible.maxY - panelSize.height - edgeInset),
            width: panelSize.width,
            height: panelSize.height
        )
    }

    private func attachedEdge(for frame: NSRect) -> ProfitSignalAttachedEdge {
        let screen = screen(containing: frame) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.frame ?? frame
        let distances: [(ProfitSignalAttachedEdge, CGFloat)] = [
            (.left, abs(frame.minX - visible.minX)),
            (.right, abs(visible.maxX - frame.maxX)),
            (.top, abs(visible.maxY - frame.maxY)),
            (.bottom, abs(frame.minY - visible.minY))
        ]
        guard let nearest = distances.min(by: { $0.1 < $1.1 }), nearest.1 <= 1 else {
            return .none
        }
        return nearest.0
    }

    private func screen(containing frame: NSRect) -> NSScreen? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { $0.frame.contains(center) }
    }

    private func saveFrame(_ frame: NSRect) {
        defaults.set("\(frame.origin.x),\(frame.origin.y)", forKey: positionKey)
    }
}

struct ProfitSignalView: View {
    @ObservedObject var model: PortfolioModel
    @ObservedObject var effectState: ProfitSignalEffectState
    @AppStorage("profitSignalFlashEnabled") private var flashEnabled = true
    @AppStorage("profitSignalSize") private var signalSizeName = "medium"
    let onTap: () -> Void
    let onHoverChanged: (Bool) -> Void
    let onDragChanged: () -> Void
    let onDragEnded: () -> Void
    @State private var flashOpacity: Double = 0
    @State private var snapScale: CGFloat = 1

    var body: some View {
        ZStack {
            Image(nsImage: signalImage)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: signalSize.width, height: signalSize.height)
                .frame(width: 150, height: 66, alignment: signalAlignment)

            lightGlow(opacity: flashOpacity, scale: 1.18)
        }
        .frame(width: 150, height: 66)
        .scaleEffect(snapScale)
        .contentShape(Rectangle())
        .onHover { hovering in
            onHoverChanged(hovering)
        }
        .onChange(of: model.signalPulseID) { _, _ in
            guard flashEnabled, !model.allFundsOfficial else { return }
            flashOpacity = 0.46
            withAnimation(.easeOut(duration: 0.65)) {
                flashOpacity = 0
            }
        }
        .onChange(of: effectState.snapPulseID) { _, _ in
            snapScale = 0.94
            withAnimation(.interpolatingSpring(stiffness: 420, damping: 18)) {
                snapScale = 1.0
            }
        }
        .onTapGesture(perform: onTap)
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { _ in onDragChanged() }
                .onEnded { _ in onDragEnded() }
        )
        .help(helpText)
    }

    private var signalAlignment: Alignment {
        switch effectState.attachedEdge {
        case .left:
            return .leading
        case .right:
            return .trailing
        case .top:
            return .top
        case .bottom:
            return .bottom
        case .none:
            return .center
        }
    }

    private enum SignalLight {
        case red
        case yellow
        case green
        case none
    }

    private var activeLight: SignalLight {
        if model.isRefreshing || (model.hasAnyEstimate && !model.dataComplete) {
            return .yellow
        }
        guard model.hasAnyEstimate else { return .none }
        return model.todayProfit >= 0 ? .red : .green
    }

    private var signalColor: Color {
        switch activeLight {
        case .red: .red
        case .yellow: .yellow
        case .green: .green
        case .none: .gray
        }
    }

    private var signalImage: NSImage {
        let resourceName: String
        switch activeLight {
        case .red:
            resourceName = "traffic-red"
        case .yellow, .none:
            resourceName = "traffic-yellow"
        case .green:
            resourceName = "traffic-green"
        }
        if let url = Bundle.main.url(forResource: resourceName, withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSImage(size: NSSize(width: 132, height: 58))
    }

    private var signalSize: CGSize {
        switch signalSizeName {
        case "small":
            CGSize(width: 118, height: 52)
        case "large":
            CGSize(width: 150, height: 66)
        default:
            CGSize(width: 132, height: 58)
        }
    }

    private func lightGlow(opacity: Double, scale: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [
                        signalColor.opacity(opacity),
                        signalColor.opacity(opacity * 0.36),
                        Color.clear
                    ],
                    center: .center,
                    startRadius: 2,
                    endRadius: 18
                )
            )
            .frame(width: 32 * scale, height: 32 * scale)
            .blendMode(.screen)
            .offset(activeLightOffset)
            .allowsHitTesting(false)
    }

    private var activeLightOffset: CGSize {
        switch activeLight {
        case .red:
            return CGSize(width: -38, height: 0)
        case .yellow, .none:
            return CGSize(width: 0, height: 0)
        case .green:
            return CGSize(width: 38, height: 0)
        }
    }

    private func signalLight(_ light: SignalLight, active: Bool) -> some View {
        let color = color(for: light)
        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.black,
                            Color.black.opacity(0.78),
                            Color.white.opacity(0.10)
                        ],
                        center: .center,
                        startRadius: 10,
                        endRadius: 25
                    )
                )
                .frame(width: 48, height: 48)
                .overlay(
                    Circle()
                        .stroke(Color.black.opacity(0.90), lineWidth: 4)
                )
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(0.24), lineWidth: 1.2)
                        .padding(4)
                )
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.white.opacity(active ? 0.58 : 0.25),
                            color.opacity(active ? 1.00 : 0.72),
                            color.opacity(active ? 0.94 : 0.52),
                            darkerColor(for: light).opacity(active ? 0.98 : 0.48)
                        ],
                        center: .center,
                        startRadius: 1,
                        endRadius: 21
                    )
                )
                .frame(width: 38, height: 38)
                .shadow(color: active ? color.opacity(0.90) : color.opacity(0.25), radius: active ? 9 : 2)
                .overlay(dotPattern(active: active))
                .clipShape(Circle())
            Circle()
                .stroke(Color.white.opacity(active ? 0.44 : 0.24), lineWidth: 1.2)
                .frame(width: 38, height: 38)
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.white.opacity(active ? 0.74 : 0.36),
                            Color.white.opacity(0.08)
                        ],
                        center: .center,
                        startRadius: 1,
                        endRadius: 8
                    )
                )
                .frame(width: 16, height: 11)
                .offset(x: -8, y: -10)
        }
    }

    private func dotPattern(active: Bool) -> some View {
        ZStack {
            ForEach(0..<7, id: \.self) { row in
                ForEach(0..<7, id: \.self) { column in
                    Circle()
                        .fill(Color.white.opacity(active ? 0.18 : 0.09))
                        .frame(width: 2.5, height: 2.5)
                        .offset(
                            x: CGFloat(column - 3) * 5.0 + (row.isMultiple(of: 2) ? 0 : 2.5),
                            y: CGFloat(row - 3) * 5.0
                        )
                }
            }
        }
    }

    private func color(for light: SignalLight) -> Color {
        switch light {
        case .red: Color(red: 1.0, green: 0.03, blue: 0.02)
        case .yellow: Color(red: 1.0, green: 0.72, blue: 0.02)
        case .green: Color(red: 0.02, green: 0.95, blue: 0.10)
        case .none: .gray
        }
    }

    private func darkerColor(for light: SignalLight) -> Color {
        switch light {
        case .red: Color(red: 0.42, green: 0.0, blue: 0.0)
        case .yellow: Color(red: 0.50, green: 0.30, blue: 0.0)
        case .green: Color(red: 0.0, green: 0.34, blue: 0.03)
        case .none: Color.black.opacity(0.45)
        }
    }

    private var shortProfitText: String {
        guard model.hasAnyEstimate else { return "--" }
        let absValue = abs(model.todayProfit)
        if absValue >= 10_000 {
            return "\(oneDecimal(absValue / 10_000))w"
        }
        if absValue >= 1_000 {
            return "\(oneDecimal(absValue / 1_000))k"
        }
        return integer(absValue)
    }

    private var hoverText: String {
        guard model.hasAnyEstimate else { return "暂无数据" }
        if model.allFundsOfficial {
            return "今日收官 \(shortProfitText)"
        }
        if !model.dataComplete {
            return "\(shortProfitText) · \(model.dataCompletenessText)"
        }
        return "\(shortProfitText) · \(statusText)"
    }

    private var statusText: String {
        if model.isRefreshing { return "刷新中" }
        if !model.hasAnyEstimate { return "无数据" }
        if !model.dataComplete { return model.dataCompletenessText }
        return model.todayProfit >= 0 ? "今日赚" : "今日亏"
    }

    private var helpText: String {
        if model.hasAnyEstimate {
            return "今日\(model.todayProfit >= 0 ? "赚" : "亏") \(fullMoney(model.todayProfit))，点击打开今日基金"
        }
        return "点击打开今日基金"
    }

    private func integer(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "0"
    }

    private func oneDecimal(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        return formatter.string(from: NSNumber(value: value)) ?? "0.0"
    }

    private func fullMoney(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let amount = formatter.string(from: NSNumber(value: abs(value))) ?? "0.00"
        return "¥\(amount)"
    }
}

struct ProfitSignalHoverView: View {
    @ObservedObject var model: PortfolioModel

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(signalColor)
                .frame(width: 7, height: 7)
            Text(hoverText)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.9))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 10)
        .frame(width: 138, height: 30)
        .background(.black.opacity(0.80), in: Capsule())
        .overlay(
            Capsule()
                .stroke(signalColor.opacity(0.25), lineWidth: 0.8)
        )
    }

    private var signalColor: Color {
        if model.isRefreshing || (model.hasAnyEstimate && !model.dataComplete) {
            return .yellow
        }
        guard model.hasAnyEstimate else { return .gray }
        return model.todayProfit >= 0 ? .red : .green
    }

    private var hoverText: String {
        guard model.hasAnyEstimate else { return "暂无数据" }
        if !model.dataComplete {
            return "\(shortProfitText) · \(model.dataCompletenessText)"
        }
        return "\(shortProfitText) · \(statusText)"
    }

    private var statusText: String {
        if model.isRefreshing { return "刷新中" }
        if !model.hasAnyEstimate { return "无数据" }
        if !model.dataComplete { return model.dataCompletenessText }
        return model.todayProfit >= 0 ? "今日赚" : "今日亏"
    }

    private var shortProfitText: String {
        guard model.hasAnyEstimate else { return "--" }
        let absValue = abs(model.todayProfit)
        if absValue >= 10_000 {
            return "\(oneDecimal(absValue / 10_000))w"
        }
        if absValue >= 1_000 {
            return "\(oneDecimal(absValue / 1_000))k"
        }
        return integer(absValue)
    }

    private func integer(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "0"
    }

    private func oneDecimal(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        return formatter.string(from: NSNumber(value: value)) ?? "0.0"
    }
}

enum FundNotchMetrics {
    static let outerCornerRadius: CGFloat = 36
    static let contentCornerRadius: CGFloat = 20
    static let smallCornerRadius: CGFloat = 14
}

struct BottomRoundedRectangle: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = min(radius, rect.width / 2, rect.height / 2)
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - r, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - r),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

struct HiddenScrollerView<Content: View>: NSViewRepresentable {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        let hostingView = NSHostingView(rootView: content)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = hostingView
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor)
        ])
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        if let hostingView = scrollView.documentView as? NSHostingView<Content> {
            hostingView.rootView = content
        }
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
    }
}

struct PortfolioPanelView: View {
    @ObservedObject var model: PortfolioModel
    var onOpenClient: () -> Void = {}
    @AppStorage("portfolioPanelTheme") private var panelTheme = "dark"
    @AppStorage("hideNotchProfitAmount") private var hideNotchProfitAmount = false
    @State private var showingDataDetails = ProcessInfo.processInfo.environment["FUNDNOTCH_SHOW_DATA_DETAILS"] == "1"
    @State private var showingHistoryDetails = false
    @State private var hoveredFundCode: String?
    @State private var selectedFundCode: String?

    private var isDayTheme: Bool { panelTheme == "day" }
    private var panelBackground: Color { isDayTheme ? Color(red: 0.965, green: 0.965, blue: 0.953) : Color(red: 0.055, green: 0.058, blue: 0.064) }
    private var panelSurface: Color { isDayTheme ? Color.white.opacity(0.90) : Color(red: 0.082, green: 0.086, blue: 0.094) }
    private var panelSurfaceRaised: Color { isDayTheme ? Color(red: 0.938, green: 0.938, blue: 0.925) : Color.white.opacity(0.045) }
    private var panelLine: Color { isDayTheme ? Color.black.opacity(0.085) : Color.white.opacity(0.085) }
    private var mutedText: Color { isDayTheme ? Color.black.opacity(0.42) : Color.white.opacity(0.43) }
    private var softText: Color { isDayTheme ? Color.black.opacity(0.64) : Color.white.opacity(0.66) }
    private var primaryText: Color { isDayTheme ? Color.black.opacity(0.90) : Color.white.opacity(0.92) }
    private var strongText: Color { isDayTheme ? Color.black.opacity(0.84) : Color.white.opacity(0.86) }
    private var overlayScrim: Color { isDayTheme ? Color(red: 0.965, green: 0.965, blue: 0.953).opacity(0.86) : Color.black.opacity(0.74) }
    private var subtleFill: Color { isDayTheme ? Color.black.opacity(0.052) : Color.white.opacity(0.060) }
    private var hairline: Color { isDayTheme ? Color.black.opacity(0.055) : Color.white.opacity(0.052) }
    private var cardShadow: Color { isDayTheme ? Color.black.opacity(0.045) : Color.black.opacity(0.22) }
    private var gainTint: Color { Color(red: 0.96, green: 0.25, blue: 0.29) }
    private var lossTint: Color { Color(red: 0.10, green: 0.74, blue: 0.36) }

    var body: some View {
        ZStack(alignment: .top) {
            mainContent
            if showingDataDetails {
                overlayScrim
                    .frame(width: 560, height: 234)
                    .padding(.top, 28)
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.14)) {
                            showingDataDetails = false
                        }
                    }
                dataDetailsOverlay
                    .padding(.top, 28)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
            if showingHistoryDetails {
                overlayScrim
                    .frame(width: 560, height: 234)
                    .padding(.top, 28)
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.14)) {
                            showingHistoryDetails = false
                        }
                    }
                historyDetailsOverlay
                    .padding(.top, 28)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
            if let row = selectedFundRow {
                overlayScrim
                    .frame(width: 560, height: 234)
                    .padding(.top, 28)
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.14)) {
                            selectedFundCode = nil
                        }
                    }
                fundInsightOverlay(row)
                    .padding(.top, 28)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .frame(width: 560, height: 262, alignment: .topLeading)
        .background(panelBackground)
        .clipShape(BottomRoundedRectangle(radius: FundNotchMetrics.outerCornerRadius))
        .overlay(
            BottomRoundedRectangle(radius: FundNotchMetrics.outerCornerRadius)
                .stroke(panelLine, lineWidth: 1)
        )
        .preferredColorScheme(isDayTheme ? .light : .dark)
    }

    private var selectedFundRow: FundRow? {
        guard let selectedFundCode else { return nil }
        return model.rows.first { $0.holding.code == selectedFundCode }
    }

    private var mainContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            HStack(alignment: .top, spacing: 10) {
                compactSummary
                    .frame(width: 184)
                compactHoldings
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 27)
        .padding(.horizontal, 12)
        .padding(.bottom, 9)
        .frame(width: 560, height: 262, alignment: .topLeading)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .frame(width: 24, height: 24)
                    .background(subtleFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text("今日基金")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(primaryText)
                openClientButton
            }
            Spacer()
            HStack(spacing: 8) {
                if model.tradingState.isClosed {
                    Text(model.tradingState.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(softText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(subtleFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                } else if let quote = model.shanghaiIndex {
                    marketIndexPill(quote, label: "上证")
                } else {
                    Text(model.isRefreshing ? "同步中" : model.tradingState.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(mutedText)
                }
                themeToggleButton
            }
        }
    }

    private var openClientButton: some View {
        Button {
            onOpenClient()
        } label: {
            Image(systemName: "rectangle.inset.filled.and.person.filled")
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(subtleFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(panelLine.opacity(0.75), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
        .foregroundStyle(softText)
        .help("打开今日基金客户端")
    }

    private var themeToggleButton: some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) {
                panelTheme = isDayTheme ? "dark" : "day"
            }
        } label: {
            Image(systemName: isDayTheme ? "moon.fill" : "sun.max.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(subtleFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(panelLine.opacity(0.75), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
        .foregroundStyle(softText)
        .help(isDayTheme ? "切换夜间模式" : "切换白天模式")
    }

    private var completenessPill: some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) {
                showingHistoryDetails = false
                selectedFundCode = nil
                showingDataDetails.toggle()
            }
        } label: {
            HStack(spacing: 4) {
                Text(model.dataComplete ? "\(model.updatedFundCount)/\(model.holdings.count) 最新" : model.dataCompletenessText)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .rotationEffect(.degrees(showingDataDetails ? 180 : 0))
            }
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(model.dataComplete ? lossTint : Color.orange.opacity(0.95))
            .padding(.horizontal, 7)
            .padding(.vertical, 4.5)
            .background(
                (model.dataComplete ? lossTint : Color.orange).opacity(isDayTheme ? 0.09 : 0.11),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke((model.dataComplete ? lossTint : Color.orange).opacity(0.16), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .help("查看每只基金的数据时间和更新状态")
    }

    private var dataDetailsOverlay: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield")
                    .foregroundStyle(model.dataComplete ? Color.green : Color.orange)
                Text("数据状态")
                    .font(.system(size: 12, weight: .semibold))
                Text(model.dataCompletenessText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(mutedText)
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        showingDataDetails = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(subtleFill, in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(softText)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)

            Divider().overlay(panelLine)

            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.cyan.opacity(0.85))
                Text("「算」根据最新披露持仓与股票实时行情计算；持仓披露存在滞后，净值更新后以官方结果为准。")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 24)

            Divider().overlay(hairline)

            ForEach(model.rows) { row in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.holding.name)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(strongText)
                            .lineLimit(1)
                        Text(money(row.holding.marketValue))
                            .font(.system(size: 8))
                            .foregroundStyle(mutedText)
                    }
                    .frame(width: 148, alignment: .leading)

                    Text(freshnessTitle(row.freshness))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(freshnessTint(row.freshness))
                        .frame(width: 30, alignment: .leading)

                    Text(row.estimate.map { estimate in
                        switch estimate.dataSource {
                        case .official: "净"
                        case .modeled: "算"
                        case .estimate: "估"
                        }
                    } ?? "--")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(row.hasData ? softText : mutedText)
                        .frame(width: 34, alignment: .leading)

                    Text(detailMessage(for: row))
                        .font(.system(size: 9))
                        .foregroundStyle(row.freshnessIsFresh ? mutedText : Color.orange.opacity(0.86))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        Task { await model.refresh(code: row.holding.code) }
                    } label: {
                        Image(systemName: model.refreshingCodes.contains(row.holding.code) ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(subtleFill, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(softText)
                    .disabled(model.refreshingCodes.contains(row.holding.code))
                    .help("单独重试 \(row.holding.name)")
                }
                .padding(.horizontal, 12)
                .frame(height: 28)
                Divider().overlay(hairline)
            }
        }
        .frame(width: 536, height: 210, alignment: .top)
        .background(isDayTheme ? Color(red: 0.985, green: 0.980, blue: 0.955) : Color(nsColor: .windowBackgroundColor).opacity(0.98))
        .clipShape(RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous)
                .stroke(panelLine.opacity(1.25), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
    }

    private func fundInsightOverlay(_ row: FundRow) -> some View {
        let drivers = Array((row.estimate?.drivers ?? []).prefix(3))
        let exposure = portfolioExposure(for: row)

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "scope")
                    .foregroundStyle(Color.purple.opacity(0.92))
                Text("基金洞察")
                    .font(.system(size: 12, weight: .semibold))
                if let estimate = row.estimate {
                    sourceBadge(estimate, compact: false)
                }
                Spacer()
                Text(model.dataComplete ? "数据最新" : "数据不完整")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(model.dataComplete ? lossTint : Color.orange)
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        selectedFundCode = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(subtleFill, in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(softText)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)

            Divider().overlay(panelLine)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.holding.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(strongText)
                        .lineLimit(1)
                    Text("\(row.holding.code) · \(insightSourceSummary(for: row))")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(mutedText)
                        .lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text("今日影响")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(mutedText)
                    Text(row.hasData ? signedMoney(row.todayProfit) : "--")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(rowValueTint(row, value: row.todayProfit))
                        .monospacedDigit()
                    Text(row.hasData ? signedPercent(row.estimatePercent) : "--")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(rowValueTint(row, value: row.estimatePercent).opacity(0.86))
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 50)

            Divider().overlay(hairline)

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.estimatePercent >= 0 ? "今天为什么上涨" : "今天为什么下跌")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(strongText)

                    if drivers.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("当前数据源没有返回可核验的重仓股贡献。")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(softText)
                            Text("仍可依据基金涨跌与组合影响判断，但不展示推测性原因。")
                                .font(.system(size: 8.5))
                                .foregroundStyle(mutedText)
                        }
                        .padding(.top, 5)
                    } else {
                        ForEach(Array(drivers.enumerated()), id: \.element.id) { index, driver in
                            insightDriverRow(index: index, driver: driver)
                        }
                    }
                }
                .frame(width: 306, alignment: .topLeading)

                Rectangle()
                    .fill(hairline)
                    .frame(width: 1, height: 98)

                VStack(alignment: .leading, spacing: 6) {
                    Text("和我有什么关系")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(strongText)
                    HStack(alignment: .firstTextBaseline) {
                        Text("组合暴露")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(mutedText)
                        Spacer()
                        Text(String(format: "%.0f%%", exposure * 100))
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(exposure >= 0.45 ? Color.orange : softText)
                            .monospacedDigit()
                    }
                    ProgressView(value: exposure)
                        .progressViewStyle(.linear)
                        .tint(exposure >= 0.45 ? Color.orange : Color.purple.opacity(0.9))
                    Text(insightRiskText(for: row, exposure: exposure))
                        .font(.system(size: 8.3, weight: .medium))
                        .foregroundStyle(mutedText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .frame(width: 536, height: 210, alignment: .top)
        .background(isDayTheme ? Color(red: 0.985, green: 0.980, blue: 0.955) : Color(nsColor: .windowBackgroundColor).opacity(0.98))
        .clipShape(RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous)
                .stroke(panelLine.opacity(1.25), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
    }

    private func insightDriverRow(index: Int, driver: FundDriver) -> some View {
        HStack(spacing: 7) {
            Text(String(format: "%02d", index + 1))
                .font(.system(size: 7.5, weight: .bold, design: .rounded))
                .foregroundStyle(mutedText)
                .frame(width: 21, height: 21)
                .background(subtleFill, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(driver.name)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(strongText)
                    .lineLimit(1)
                Text("权重 \(String(format: "%.1f", driver.weight))%")
                    .font(.system(size: 7.5, weight: .medium))
                    .foregroundStyle(mutedText)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(signedPercent(driver.changePercent))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(driver.changePercent >= 0 ? gainTint : lossTint)
                Text("贡献 \(signedPercent(driver.contributionPercent))")
                    .font(.system(size: 7.5, weight: .medium))
                    .foregroundStyle(mutedText)
            }
            .monospacedDigit()
        }
        .frame(height: 27)
    }

    private func portfolioExposure(for row: FundRow) -> Double {
        guard model.importedAssets > 0 else { return 0 }
        return min(max(row.holding.marketValue / model.importedAssets, 0), 1)
    }

    private func insightSourceSummary(for row: FundRow) -> String {
        guard let estimate = row.estimate else { return "暂无估值" }
        switch estimate.dataSource {
        case .official:
            return "官方净值 \(estimate.gztime)"
        case .estimate:
            return "第三方估值 \(estimate.gztime)"
        case .modeled:
            if let coverage = estimate.holdingsCoverage {
                return "自算覆盖 \(String(format: "%.0f", coverage))% · \(estimate.gztime)"
            }
            return "披露持仓自算 \(estimate.gztime)"
        }
    }

    private func insightRiskText(for row: FundRow, exposure: Double) -> String {
        if exposure >= 0.45 {
            return "该基金占组合较高；若今日涨跌反转，组合波动会被明显放大。"
        }
        if abs(row.estimatePercent) >= 4 {
            return "今日波动较大，重点观察重仓股是否同步回落，不宜只根据估值追涨杀跌。"
        }
        return "当前影响可控；继续观察估值方向与盘后官方净值是否一致。"
    }

    private var historyDetailsOverlay: some View {
        let report = model.combinedAccuracyReport
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal")
                    .foregroundStyle(Color.purple.opacity(0.92))
                Text("估值验证")
                    .font(.system(size: 12, weight: .semibold))
                Text(report.sampleCount > 0 ? "近 \(report.sampleCount) 次" : "数据积累中")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(mutedText)
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        showingHistoryDetails = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(subtleFill, in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(softText)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)

            Divider().overlay(panelLine)

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    accuracyMetric(
                        title: "平均误差",
                        value: report.sampleCount > 0 ? "±\(String(format: "%.2f", report.meanAbsoluteError))%" : "--",
                        tint: Color.orange
                    )
                    accuracyMetric(
                        title: "方向命中",
                        value: report.sampleCount > 0 ? "\(String(format: "%.0f", report.directionHitRate))%" : "--",
                        tint: report.directionHitRate >= 70 ? lossTint : Color.orange
                    )
                    accuracyMetric(
                        title: "最大偏差",
                        value: report.sampleCount > 0 ? "\(String(format: "%.2f", report.maximumAbsoluteError))%" : "--",
                        tint: softText
                    )
                }
                .frame(width: 126, alignment: .topLeading)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("自算与官方净值")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(strongText)
                        Spacer()
                        HStack(spacing: 8) {
                            accuracyLegend(title: "自算", tint: gainTint)
                            accuracyLegend(title: "官方", tint: Color.purple.opacity(0.92))
                        }
                    }
                    accuracyComparisonChart(samples: report.samples)
                        .frame(height: 72)

                    if report.samples.isEmpty {
                        Text("盘中自算结果会在官方净值公布后自动验证；至少积累 1 个交易日后显示误差。")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(mutedText)
                            .lineLimit(2)
                    } else {
                        HStack(spacing: 6) {
                            ForEach(Array(report.samples.suffix(3))) { sample in
                                accuracySampleCell(sample)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .frame(width: 536, height: 188, alignment: .top)
        .background(isDayTheme ? Color(red: 0.985, green: 0.980, blue: 0.955) : Color(nsColor: .windowBackgroundColor).opacity(0.98))
        .clipShape(RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous)
                .stroke(panelLine.opacity(1.25), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
    }

    private func accuracyMetric(title: String, value: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(mutedText)
            Spacer(minLength: 6)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .padding(.horizontal, 8)
        .frame(height: 29)
        .background(panelSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func accuracyLegend(title: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(tint)
                .frame(width: 5, height: 5)
            Text(title)
                .font(.system(size: 7.5, weight: .medium))
                .foregroundStyle(mutedText)
        }
    }

    private func accuracyComparisonChart(samples: [EstimateAccuracySample]) -> some View {
        GeometryReader { proxy in
            let recent = Array(samples.suffix(12))
            let values = recent.flatMap { [$0.modeledPercent, $0.actualPercent] }
            let minValue = min(values.min() ?? -1, 0)
            let maxValue = max(values.max() ?? 1, 0)
            let span = max(maxValue - minValue, 0.1)
            let width = max(proxy.size.width, 1)
            let height = max(proxy.size.height, 1)

            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(panelSurface)

                ForEach(1..<3, id: \.self) { index in
                    Rectangle()
                        .fill(hairline)
                        .frame(height: 1)
                        .position(x: width / 2, y: height * CGFloat(index) / 3)
                }

                accuracyPath(
                    samples: recent,
                    value: \.modeledPercent,
                    minValue: minValue,
                    span: span,
                    size: proxy.size
                )
                .stroke(gainTint, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))

                accuracyPath(
                    samples: recent,
                    value: \.actualPercent,
                    minValue: minValue,
                    span: span,
                    size: proxy.size
                )
                .stroke(Color.purple.opacity(0.92), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))

                if recent.count < 2 {
                    Text("等待更多盘后验证")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(mutedText)
                }
            }
        }
    }

    private func accuracyPath(
        samples: [EstimateAccuracySample],
        value: KeyPath<EstimateAccuracySample, Double>,
        minValue: Double,
        span: Double,
        size: CGSize
    ) -> Path {
        Path { path in
            guard samples.count > 1 else { return }
            for index in samples.indices {
                let progress = Double(index) / Double(samples.count - 1)
                let x = progress * max(size.width, 1)
                let normalized = (samples[index][keyPath: value] - minValue) / span
                let y = max(size.height, 1) - normalized * max(size.height, 1)
                let point = CGPoint(x: x, y: y)
                if index == samples.startIndex {
                    path.move(to: point)
                } else {
                    path.addLine(to: point)
                }
            }
        }
    }

    private func accuracySampleCell(_ sample: EstimateAccuracySample) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(shortAccuracyDate(sample.date))
                .font(.system(size: 7, weight: .medium))
                .foregroundStyle(mutedText)
            Text("\(signedPercent(sample.modeledPercent)) / \(signedPercent(sample.actualPercent))")
                .font(.system(size: 7.5, weight: .semibold, design: .rounded))
                .foregroundStyle(softText)
                .monospacedDigit()
            Text("误差 \(signedPercent(sample.error))")
                .font(.system(size: 7, weight: .medium))
                .foregroundStyle(abs(sample.error) <= 0.2 ? lossTint : Color.orange)
                .monospacedDigit()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func shortAccuracyDate(_ date: String) -> String {
        let parts = date.split(separator: "-")
        guard parts.count == 3 else { return date }
        return "\(parts[1])/\(parts[2])"
    }

    private func historyStat(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(panelSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func historySparkline(points: [PortfolioHistoryPoint], value: KeyPath<PortfolioHistoryPoint, Double>, tint: Color) -> some View {
        GeometryReader { proxy in
            let values = points.map { $0[keyPath: value] }
            let minValue = values.min() ?? 0
            let maxValue = values.max() ?? 0
            let span = max(maxValue - minValue, 1)
            let width = max(proxy.size.width, 1)
            let height = max(proxy.size.height, 1)

            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(panelSurface)
                Path { path in
                    guard values.count > 1 else { return }
                    for index in values.indices {
                        let progress = values.count == 1 ? 0 : Double(index) / Double(values.count - 1)
                        let x = progress * width
                        let y = height - ((values[index] - minValue) / span * height)
                        let point = CGPoint(x: x, y: y)
                        if index == values.startIndex {
                            path.move(to: point)
                        } else {
                            path.addLine(to: point)
                        }
                    }
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                if values.count <= 1 {
                    Text("再刷新几次后生成曲线")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(mutedText)
                }
            }
        }
    }

    private func marketIndexPill(_ quote: MarketIndexQuote, label: String) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .foregroundStyle(softText)
            Text(plainNumber(quote.price))
                .monospacedDigit()
            Text(signedPercent(quote.changePercent))
                .monospacedDigit()
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(indexTint(quote))
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(subtleFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var compactSummary: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(model.allFundsOfficial ? "今日收官" : "今日收益")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(mutedText)
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        hideNotchProfitAmount.toggle()
                    }
                } label: {
                    Image(systemName: hideNotchProfitAmount ? "eye.slash" : "eye")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(mutedText)
                .help(hideNotchProfitAmount ? "显示今日收益" : "隐藏今日收益")
                .accessibilityLabel(hideNotchProfitAmount ? "显示今日收益" : "隐藏今日收益")
                Spacer()
                Text(summarySourceLabel)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(softText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(subtleFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }

            Text(
                hideNotchProfitAmount
                    ? "¥ ••••"
                    : (model.hasAnyEstimate ? signedMoney(model.todayProfit) : "--")
            )
                .font(.system(size: 29, weight: .semibold))
                .foregroundStyle(hideNotchProfitAmount ? strongText : todayProfitTint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .padding(.top, 7)

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    showingHistoryDetails = false
                    selectedFundCode = nil
                    showingDataDetails = true
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(model.dataComplete ? lossTint : Color.orange)
                        .frame(width: 5, height: 5)
                    Text(confidenceSummaryText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(model.dataComplete ? mutedText : Color.orange.opacity(0.88))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 3)
            .help(summaryFootnote)

            Spacer(minLength: 8)
            Divider().overlay(hairline)
                .padding(.bottom, 9)

            HStack(spacing: 0) {
                summaryStat(title: "总资产", value: money(model.totalAssets), tint: strongText)
                Rectangle()
                    .fill(hairline)
                    .frame(width: 1, height: 28)
                    .padding(.horizontal, 9)
                summaryStat(
                    title: "平均估值",
                    value: model.hasAnyEstimate ? signedPercent(averageEstimatePercent) : "--",
                    tint: model.hasAnyEstimate ? (averageEstimatePercent >= 0 ? gainTint : lossTint) : mutedText
                )
            }
        }
        .padding(11)
        .frame(height: 188, alignment: .topLeading)
        .background(panelSurface, in: RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous)
                .stroke(panelLine.opacity(0.8), lineWidth: 1)
        )
        .shadow(color: cardShadow, radius: 10, y: 3)
    }

    private var compactHoldings: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Text("持仓")
                        .foregroundStyle(softText)
                    Text("\(model.rows.count)")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(mutedText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(subtleFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("今日")
                    .frame(width: 58, alignment: .trailing)
                Text("持有")
                    .frame(width: 80, alignment: .trailing)
            }
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(mutedText)
            .padding(.horizontal, 14)
            .frame(height: 24)
            .background(panelSurface)

            Divider().overlay(hairline)

            HiddenScrollerView {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        Button {
                            onOpenClient()
                        } label: {
                            compactHoldingRow(row)
                        }
                        .buttonStyle(.plain)
                        .help("在客户端查看 \(row.holding.name) 的详细分析")
                        Divider().overlay(hairline)
                    }
                }
            }
            .frame(height: 163)
            .background(panelSurface)
        }
        .frame(height: 188)
        .clipShape(RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous)
                .stroke(panelLine.opacity(0.8), lineWidth: 1)
        )
        .shadow(color: cardShadow, radius: 10, y: 3)
    }

    private func compactHoldingRow(_ row: FundRow) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(row.holding.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(strongText)
                        .lineLimit(1)
                    if let estimate = row.estimate {
                        sourceBadge(estimate, compact: true)
                    }
                    freshnessBadge(row.freshness, compact: true)
                }
                Text(compactSubtitle(for: row))
                    .font(.system(size: 9))
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.hasData ? signedMoney(row.todayProfit) : "--")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(rowValueTint(row, value: row.todayProfit))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                Text(row.hasData ? signedPercent(row.estimatePercent) : "--")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(rowValueTint(row, value: row.estimatePercent).opacity(0.82))
                    .lineLimit(1)
            }
            .monospacedDigit()
            .frame(width: 58, alignment: .trailing)
            VStack(alignment: .trailing, spacing: 2) {
                Text(signedMoney(row.holdingProfit))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(holdingValueTint(row.holdingProfit))
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
                Text(signedPercent(row.holdingReturnPercent))
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(holdingValueTint(row.holdingProfit).opacity(0.82))
                    .lineLimit(1)
            }
            .monospacedDigit()
            .frame(width: 80, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 41)
        .background(hoveredFundCode == row.holding.code ? subtleFill.opacity(0.75) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.10)) {
                hoveredFundCode = hovering ? row.holding.code : nil
            }
        }
    }

    private var summaryFootnote: String {
        if !model.dataComplete {
            if model.hasAnyEstimate {
                return "部分数据沿用上次结果"
            }
            if model.hasRecentOfficialData {
                return "盘中估值已停止 · 显示最近净值"
            }
            return "暂未获取到数据"
        }
        if model.allFundsOfficial {
            return "全部基金已更新净值"
        }
        if model.hasModeledEstimate {
            return "按披露持仓与实时行情自算"
        }
        return "按当前持仓金额估算"
    }

    private var summarySourceLabel: String {
        if model.allFundsOfficial { return "净值" }
        if model.hasModeledEstimate { return "自算" }
        if model.hasAnyEstimate { return "估算" }
        if model.hasRecentOfficialData { return "最近净值" }
        return "暂无"
    }

    private var confidenceSummaryText: String {
        guard model.dataComplete else { return model.dataCompletenessText }
        let samples = model.combinedAccuracyReport.sampleCount
        if samples >= 5 {
            return "\(model.updatedFundCount)/\(model.holdings.count) 最新 · 已验证 \(samples) 次"
        }
        if model.hasModeledEstimate {
            return "\(model.updatedFundCount)/\(model.holdings.count) 最新 · 校准中"
        }
        return "\(model.updatedFundCount)/\(model.holdings.count) 最新"
    }

    private func summaryStat(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func compactMetric(title: String, value: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(mutedText)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
    }

    private func historyMetricButton(title: String, value: String, tint: Color) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) {
                showingDataDetails = false
                showingHistoryDetails.toggle()
            }
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(mutedText)
                Spacer(minLength: 8)
                Text(value)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                Image(systemName: "chevron.right")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(mutedText)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("查看历史收益曲线")
    }

    private func sourceBadge(_ estimate: FundEstimate, compact: Bool) -> some View {
        let label: String
        let tint: Color
        let help: String
        switch estimate.dataSource {
        case .official:
            label = "净"
            tint = .cyan
            help = "基金公司公布的官方净值"
        case .modeled:
            label = "算"
            tint = .purple
            if let coverage = estimate.holdingsCoverage,
               let quoted = estimate.quotedHoldings,
               let disclosed = estimate.disclosedHoldings {
                var detail = "根据披露持仓与实时行情自算 · 覆盖 \(String(format: "%.0f", coverage))% · 行情 \(quoted)/\(disclosed)"
                if let samples = estimate.calibrationSamples, samples > 0,
                   let adjustment = estimate.calibrationAdjustment {
                    if abs(adjustment) < 0.005 {
                        detail += " · 已参考近 \(samples) 日误差"
                    } else {
                        let direction = adjustment > 0 ? "上调" : "下调"
                        detail += " · \(direction) \(String(format: "%.2f", abs(adjustment))) 个百分点（\(samples) 日校准）"
                    }
                } else {
                    detail += " · 正在积累校准样本"
                }
                help = detail
            } else {
                help = "根据披露持仓与实时行情自算"
            }
        case .estimate:
            label = "估"
            tint = .orange
            help = "第三方盘中估值"
        }
        return Text(label)
            .font(.system(size: compact ? 8 : 9, weight: .bold))
            .foregroundStyle(tint.opacity(0.95))
            .padding(.horizontal, compact ? 4 : 5)
            .padding(.vertical, compact ? 1 : 2)
            .background(
                tint.opacity(0.11),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(tint.opacity(0.22), lineWidth: 0.5)
            )
            .help(help)
    }

    @ViewBuilder
    private func freshnessBadge(_ freshness: EstimateFreshness, compact: Bool) -> some View {
        if case .stale = freshness {
            Text("旧")
                .font(.system(size: compact ? 8 : 9, weight: .bold))
                .foregroundStyle(mutedText)
                .padding(.horizontal, compact ? 4 : 5)
                .padding(.vertical, compact ? 1 : 2)
                .background(subtleFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(panelLine, lineWidth: 0.5)
                )
                .help("本次刷新失败，当前显示上次成功数据")
        }
    }

    private func compactSubtitle(for row: FundRow) -> String {
        money(row.holding.marketValue)
    }

    private func freshnessTitle(_ freshness: EstimateFreshness) -> String {
        switch freshness {
        case .fresh: "最新"
        case .stale: "旧值"
        case .missing: "缺失"
        }
    }

    private func freshnessTint(_ freshness: EstimateFreshness) -> Color {
        switch freshness {
        case .fresh: .green
        case .stale: mutedText
        case .missing: .orange
        }
    }

    private func detailMessage(for row: FundRow) -> String {
        if model.refreshingCodes.contains(row.holding.code) {
            return "正在更新…"
        }
        if let error = model.refreshErrors[row.holding.code] {
            return error
        }
        switch row.freshness {
        case .fresh:
            return "数据正常"
        case .stale:
            return "等待下次自动更新"
        case .missing:
            return "暂无可用数据"
        }
    }

    private var todayProfitTint: Color {
        guard model.hasAnyEstimate else { return mutedText }
        if !model.dataComplete { return softText }
        return model.todayProfit >= 0 ? gainTint : lossTint
    }

    private func rowValueTint(_ row: FundRow, value: Double) -> Color {
        switch row.freshness {
        case .missing:
            return mutedText
        case .stale:
            return mutedText
        case .fresh:
            return value >= 0 ? gainTint : lossTint
        }
    }

    private func holdingValueTint(_ value: Double) -> Color {
        value >= 0 ? gainTint : lossTint
    }

    private var summaryCard: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text("账户资产")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(mutedText)
                Text(money(model.totalAssets))
                    .font(.system(size: 42, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryText)
                    .monospacedDigit()
                Text("今日 \(signedMoney(model.todayProfit)) · 持有 \(signedMoney(model.holdingProfit))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(softText)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                statusPill
                Text("\(model.rows.count) 只基金")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(mutedText)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .bottomLeading)
        .background(panelSurface, in: RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous)
                .stroke(panelLine.opacity(0.85), lineWidth: 1)
        )
    }

    private var metricStrip: some View {
        HStack(spacing: 10) {
            metricTile(title: "今日估算", value: signedMoney(model.todayProfit), tint: model.todayProfit >= 0 ? gainTint : lossTint, icon: "sun.max")
            metricTile(title: "持有收益", value: signedMoney(model.holdingProfit), tint: model.holdingProfit >= 0 ? gainTint : lossTint, icon: "wallet.pass")
            metricTile(title: "平均估值", value: signedPercent(averageEstimatePercent), tint: averageEstimatePercent >= 0 ? gainTint : lossTint, icon: "waveform.path.ecg")
        }
    }

    private var holdingsSection: some View {
        VStack(spacing: 0) {
            HStack {
                Text("持仓基金")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer()
                Text("估值")
                    .frame(width: 54, alignment: .trailing)
                Text("今日")
                    .frame(width: 72, alignment: .trailing)
                Text("持有")
                    .frame(width: 78, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(mutedText)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(panelSurfaceRaised.opacity(0.72))

            ForEach(model.rows) { row in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(row.holding.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(strongText)
                                .lineLimit(1)
                            if row.hasData {
                                sourceBadge(row.estimate!, compact: false)
                            }
                            freshnessBadge(row.freshness, compact: false)
                        }
                        Text(money(row.holding.marketValue))
                            .font(.system(size: 11))
                            .foregroundStyle(mutedText)
                    }
                    Spacer()
                    Text(row.hasData ? signedPercent(row.estimatePercent) : "--")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(rowValueTint(row, value: row.estimatePercent))
                        .frame(width: 54, alignment: .trailing)
                    Text(row.hasData ? signedMoney(row.todayProfit) : "--")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(rowValueTint(row, value: row.todayProfit))
                        .frame(width: 72, alignment: .trailing)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(signedMoney(row.holdingProfit))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(holdingValueTint(row.holdingProfit))
                        Text(signedPercent(row.holdingReturnPercent))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(holdingValueTint(row.holdingProfit).opacity(0.82))
                    }
                    .monospacedDigit()
                    .frame(width: 78, alignment: .trailing)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .frame(height: 45)
                .background(panelSurface.opacity(0.86))
                Divider().overlay(hairline)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FundNotchMetrics.contentCornerRadius, style: .continuous)
                .stroke(panelLine.opacity(0.85), lineWidth: 1)
        )
    }

    private var footer: some View {
        HStack {
            if let lastError = model.lastError {
                Text(lastError)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            } else if let lastUpdated = model.lastUpdated {
                Text("刷新于 \(timeFormatter.string(from: lastUpdated))")
            } else {
                Text("等待刷新")
            }
            Spacer()
            Text("数据仅供参考")
        }
        .font(.system(size: 11))
        .foregroundStyle(mutedText)
    }

    private var statusPill: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(model.isRefreshing ? Color.orange : Color.green)
                .frame(width: 7, height: 7)
            Text(model.isRefreshing ? "同步中" : "实时估算")
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(softText)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(subtleFill, in: Capsule())
    }

    private var averageEstimatePercent: Double {
        let availableRows = model.rows.filter(\.hasData)
        let availableAssets = availableRows.reduce(0) { $0 + $1.holding.marketValue }
        guard availableAssets > 0 else { return 0 }
        return availableRows.reduce(0) {
            $0 + $1.estimatePercent * $1.holding.marketValue
        } / availableAssets
    }

    private func metricTile(title: String, value: String, tint: Color, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(softText)
                .frame(width: 28, height: 28)
                .background(subtleFill, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(mutedText)
                Text(value)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(tint)
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity)
        .background(panelSurface, in: RoundedRectangle(cornerRadius: FundNotchMetrics.smallCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FundNotchMetrics.smallCornerRadius, style: .continuous)
                .stroke(Color.white.opacity(0.055), lineWidth: 1)
        )
    }

    private var timeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }

    private var shortDateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter
    }

    private func money(_ value: Double) -> String {
        numberFormatter.positivePrefix = "¥"
        numberFormatter.negativePrefix = "¥"
        return numberFormatter.string(from: NSNumber(value: abs(value))) ?? "¥0.00"
    }

    private func signedMoney(_ value: Double) -> String {
        "¥\(plainNumber(abs(value)))"
    }

    private func unsignedMoney(_ value: Double) -> String {
        "¥\(plainNumber(abs(value)))"
    }

    private func signedNumber(_ value: Double) -> String {
        plainNumber(abs(value))
    }

    private func signedPercent(_ value: Double) -> String {
        "\(plainNumber(abs(value)))%"
    }

    private func indexTint(_ quote: MarketIndexQuote) -> Color {
        quote.change >= 0 ? .red : .green
    }

    private func plainNumber(_ value: Double) -> String {
        numberFormatter.positivePrefix = ""
        numberFormatter.negativePrefix = ""
        return numberFormatter.string(from: NSNumber(value: value)) ?? "0.00"
    }

    private var numberFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter
    }
}

private struct MarketIndexCandlestickChart: View {
    let candles: [MarketIndexCandle]
    let gainColor: Color
    let lossColor: Color
    let gridColor: Color
    let labelColor: Color

    private let visibleCount = 60
    private let ma5Color = Color(red: 0.98, green: 0.55, blue: 0.20)
    private let ma10Color = Color(red: 0.94, green: 0.27, blue: 0.60)
    private let ma20Color = Color(red: 0.20, green: 0.65, blue: 0.25)
    private let ma60Color = Color(red: 0.30, green: 0.63, blue: 0.96)

    var body: some View {
        let startIndex = max(0, candles.count - visibleCount)
        let visibleCandles = Array(candles.dropFirst(startIndex))
        let ma5 = Array(movingAverage(period: 5).dropFirst(startIndex))
        let ma10 = Array(movingAverage(period: 10).dropFirst(startIndex))
        let ma20 = Array(movingAverage(period: 20).dropFirst(startIndex))
        let ma60 = Array(movingAverage(period: 60).dropFirst(startIndex))

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 14) {
                averageLegend("MA5", color: ma5Color)
                averageLegend("MA10", color: ma10Color)
                averageLegend("MA20", color: ma20Color)
                averageLegend("MA60", color: ma60Color)
                Spacer()
            }

            Canvas { context, size in
                guard !visibleCandles.isEmpty,
                      let candleHighest = visibleCandles.map(\.high).max(),
                      let candleLowest = visibleCandles.map(\.low).min() else { return }

                let averageValues = [ma5, ma10, ma20, ma60]
                    .flatMap { $0 }
                    .compactMap { $0 }
                let highest = max(candleHighest, averageValues.max() ?? candleHighest)
                let lowest = min(candleLowest, averageValues.min() ?? candleLowest)
                let rawRange = max(highest - lowest, 0.01)
                let chartHighest = highest + rawRange * 0.08
                let chartLowest = lowest - rawRange * 0.08
                let range = chartHighest - chartLowest
                let leftInset: CGFloat = 46
                let rightInset: CGFloat = 6
                let topInset: CGFloat = 14
                let bottomInset: CGFloat = 6
                let plotWidth = max(1, size.width - leftInset - rightInset)
                let plotHeight = max(1, size.height - topInset - bottomInset)

                func y(_ value: Double) -> CGFloat {
                    topInset + CGFloat((chartHighest - value) / range) * plotHeight
                }

                for fraction in [0.0, 0.25, 0.5, 0.75, 1.0] {
                    let gridY = topInset + plotHeight * fraction
                    var path = Path()
                    path.move(to: CGPoint(x: leftInset, y: gridY))
                    path.addLine(to: CGPoint(x: size.width, y: gridY))
                    context.stroke(
                        path,
                        with: .color(gridColor),
                        style: StrokeStyle(lineWidth: 0.7, dash: [2, 3])
                    )
                    let price = chartHighest - Double(fraction) * range
                    context.draw(
                        Text(String(format: "%.0f", price))
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundColor(labelColor),
                        at: CGPoint(x: 0, y: gridY),
                        anchor: .leading
                    )
                }

                let slotWidth = plotWidth / CGFloat(visibleCandles.count)
                let bodyWidth = max(2, min(5.5, slotWidth * 0.62))
                for (index, candle) in visibleCandles.enumerated() {
                    let x = leftInset + slotWidth * (CGFloat(index) + 0.5)
                    let color = candle.close >= candle.open ? gainColor : lossColor
                    var wick = Path()
                    wick.move(to: CGPoint(x: x, y: y(candle.high)))
                    wick.addLine(to: CGPoint(x: x, y: y(candle.low)))
                    context.stroke(wick, with: .color(color.opacity(0.9)), lineWidth: 1)

                    let bodyTop = min(y(candle.open), y(candle.close))
                    let bodyBottom = max(y(candle.open), y(candle.close))
                    let bodyRect = CGRect(
                        x: x - bodyWidth / 2,
                        y: bodyTop,
                        width: bodyWidth,
                        height: max(1.5, bodyBottom - bodyTop)
                    )
                    var body = Path()
                    body.addRoundedRect(in: bodyRect, cornerSize: CGSize(width: 0.7, height: 0.7))
                    context.fill(body, with: .color(color))
                }

                drawAverage(
                    values: ma5,
                    color: ma5Color,
                    leftInset: leftInset,
                    slotWidth: slotWidth,
                    y: y,
                    context: &context
                )
                drawAverage(
                    values: ma10,
                    color: ma10Color,
                    leftInset: leftInset,
                    slotWidth: slotWidth,
                    y: y,
                    context: &context
                )
                drawAverage(
                    values: ma20,
                    color: ma20Color,
                    leftInset: leftInset,
                    slotWidth: slotWidth,
                    y: y,
                    context: &context
                )
                drawAverage(
                    values: ma60,
                    color: ma60Color,
                    leftInset: leftInset,
                    slotWidth: slotWidth,
                    y: y,
                    context: &context
                )

                if let highIndex = visibleCandles.indices.max(by: {
                    visibleCandles[$0].high < visibleCandles[$1].high
                }) {
                    let candle = visibleCandles[highIndex]
                    let x = leftInset + slotWidth * (CGFloat(highIndex) + 0.5)
                    context.draw(
                        Text("↑ \(String(format: "%.0f", candle.high))")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundColor(labelColor),
                        at: CGPoint(x: x, y: max(5, y(candle.high) - 8)),
                        anchor: .center
                    )
                }

                if let lowIndex = visibleCandles.indices.min(by: {
                    visibleCandles[$0].low < visibleCandles[$1].low
                }) {
                    let candle = visibleCandles[lowIndex]
                    let x = leftInset + slotWidth * (CGFloat(lowIndex) + 0.5)
                    context.draw(
                        Text("↓ \(String(format: "%.0f", candle.low))")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundColor(labelColor),
                        at: CGPoint(x: x, y: min(size.height - 4, y(candle.low) + 9)),
                        anchor: .center
                    )
                }
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 0) {
                ForEach(dateLabelIndices(count: visibleCandles.count), id: \.self) { index in
                    Text(shortDate(visibleCandles[index].date))
                        .frame(maxWidth: .infinity, alignment: index == 0 ? .leading : (index == visibleCandles.count - 1 ? .trailing : .center))
                }
            }
            .font(.system(size: 8.5, weight: .medium))
            .foregroundStyle(labelColor)
            .monospacedDigit()
            .padding(.leading, 46)
        }
        .padding(.vertical, 8)
    }

    private func averageLegend(_ title: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Capsule()
                .fill(color)
                .frame(width: 12, height: 2)
            Text(title)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(labelColor)
        }
    }

    private func movingAverage(period: Int) -> [Double?] {
        guard period > 0 else { return Array(repeating: nil, count: candles.count) }
        var result = Array<Double?>(repeating: nil, count: candles.count)
        var rollingSum = 0.0
        for index in candles.indices {
            rollingSum += candles[index].close
            if index >= period {
                rollingSum -= candles[index - period].close
            }
            if index >= period - 1 {
                result[index] = rollingSum / Double(period)
            }
        }
        return result
    }

    private func drawAverage(
        values: [Double?],
        color: Color,
        leftInset: CGFloat,
        slotWidth: CGFloat,
        y: (Double) -> CGFloat,
        context: inout GraphicsContext
    ) {
        var path = Path()
        var hasPoint = false
        for (index, value) in values.enumerated() {
            guard let value else {
                hasPoint = false
                continue
            }
            let point = CGPoint(
                x: leftInset + slotWidth * (CGFloat(index) + 0.5),
                y: y(value)
            )
            if hasPoint {
                path.addLine(to: point)
            } else {
                path.move(to: point)
                hasPoint = true
            }
        }
        context.stroke(path, with: .color(color), lineWidth: 1.25)
    }

    private func dateLabelIndices(count: Int) -> [Int] {
        guard count > 1 else { return count == 1 ? [0] : [] }
        return Array(Set([0, count / 4, count / 2, count * 3 / 4, count - 1])).sorted()
    }

    private func shortDate(_ raw: String?) -> String {
        guard let raw else { return "" }
        let pieces = raw.split(separator: "-")
        guard pieces.count == 3 else { return raw }
        return "\(pieces[1])/\(pieces[2])"
    }
}

struct FundDesktopClientView: View {
    private struct DriverImpact {
        let fundName: String
        let driver: FundDriver
        let amount: Double
    }

    enum Section: String, CaseIterable, Identifiable {
        case overview = "今日概览"
        case funds = "基金详情"
        case exposure = "持仓穿透"
        case benchmark = "基准与压力"
        case recommendations = "基金推荐"
        case recommendationReview = "推荐复盘"
        case validation = "估值验证"
        case alerts = "异动提醒"
        case records = "组合简报"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .overview: "sparkles.rectangle.stack"
            case .funds: "chart.pie"
            case .exposure: "square.3.layers.3d"
            case .benchmark: "gauge.with.dots.needle.67percent"
            case .recommendations: "sparkles"
            case .recommendationReview: "chart.bar.xaxis"
            case .validation: "checkmark.seal"
            case .alerts: "bell"
            case .records: "doc.text.image"
            }
        }
    }

    private enum AlertFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case important = "重要"
        case unread = "未读"

        var id: String { rawValue }
    }

    private enum AlertContent: String, CaseIterable, Identifiable {
        case behavior = "持仓异动"
        case events = "基金事件"

        var id: String { rawValue }
    }

    @ObservedObject var model: PortfolioModel
    var onManageHoldings: () -> Void = {}
    @AppStorage("portfolioPanelTheme") private var panelTheme = "dark"
    @AppStorage("clientAlertProfitThreshold") private var clientAlertProfitThreshold = 1_000.0
    @AppStorage("disciplineTakeProfitPercent") private var disciplineTakeProfitPercent = 20.0
    @AppStorage("disciplineDrawdownPercent") private var disciplineDrawdownPercent = 5.0
    @AppStorage("disciplineMaximumPositionPercent") private var disciplineMaximumPositionPercent = 35.0
    @AppStorage("clientSelectedSection") private var section: Section = .overview
    @State private var selectedFundCode: String?
    @State private var selectedRecommendationCode: String?
    @State private var selectedRecommendationHorizon = 5
    @State private var selectedReviewDate: String?
    @State private var hoveredSection: Section?
    @State private var hoveredFundCode: String?
    @State private var showsIndexOverview = false
    @State private var indexChipHovered = false
    @State private var indexCardHovered = false
    @State private var indexHoverDismissTask: Task<Void, Never>?
    @State private var alertFilter: AlertFilter = .all
    @State private var alertContent: AlertContent = .behavior

    private var isDayTheme: Bool { panelTheme == "day" }
    private var background: Color {
        isDayTheme
            ? Color(red: 0.985, green: 0.985, blue: 0.982)
            : Color(red: 0.047, green: 0.049, blue: 0.055)
    }
    private var sidebarBackground: Color {
        isDayTheme
            ? Color(red: 0.957, green: 0.961, blue: 0.965)
            : Color(red: 0.061, green: 0.064, blue: 0.071)
    }
    private var sidebarSelection: Color {
        isDayTheme
            ? Color(red: 0.918, green: 0.922, blue: 0.926)
            : Color.white.opacity(0.055)
    }
    private var sidebarSurface: Color {
        isDayTheme
            ? Color(red: 0.985, green: 0.987, blue: 0.989)
            : Color.white.opacity(0.055)
    }
    private var surface: Color {
        isDayTheme ? Color.white : Color(red: 0.078, green: 0.082, blue: 0.091)
    }
    private var raisedSurface: Color {
        isDayTheme
            ? Color(red: 0.944, green: 0.944, blue: 0.938)
            : Color.white.opacity(0.055)
    }
    private var line: Color { isDayTheme ? Color.black.opacity(0.065) : Color.white.opacity(0.085) }
    private var primaryText: Color { isDayTheme ? Color.black.opacity(0.88) : Color.white.opacity(0.92) }
    private var secondaryText: Color { isDayTheme ? Color.black.opacity(0.56) : Color.white.opacity(0.62) }
    private var mutedText: Color { isDayTheme ? Color.black.opacity(0.38) : Color.white.opacity(0.40) }
    private var gainTint: Color { Color(red: 0.96, green: 0.25, blue: 0.29) }
    private var lossTint: Color { Color(red: 0.10, green: 0.74, blue: 0.36) }
    private var accentTint: Color { Color(red: 0.64, green: 0.40, blue: 0.97) }
    private let overviewSideColumnWidth: CGFloat = 300
    private let overviewGridSpacing: CGFloat = 14

    var body: some View {
        ZStack(alignment: .topTrailing) {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 196)
                Divider().overlay(line)
                VStack(spacing: 0) {
                    topBar
                    Divider().overlay(line)
                    Group {
                        switch section {
                        case .overview:
                            overview
                        case .funds:
                            fundDetails
                        case .exposure:
                            portfolioExposureView
                        case .benchmark:
                            portfolioBenchmarkView
                        case .recommendations:
                            recommendations
                        case .recommendationReview:
                            recommendationReview
                        case .validation:
                            validation
                        case .alerts:
                            clientAlertsView
                        case .records:
                            dailyRecords
                        }
                    }
                    .id(section)
                    .transition(.opacity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            if let alert = model.activeClientAlert,
               section != .alerts {
                clientAlertToast(alert)
                    .padding(.top, 78)
                    .padding(.trailing, 22)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(50)
                    .task(id: alert.id) {
                        try? await Task.sleep(for: .seconds(7))
                        guard !Task.isCancelled else { return }
                        model.dismissActiveClientAlert()
                    }
            }
        }
        .frame(minWidth: 920, minHeight: 620)
        .background(background)
        .preferredColorScheme(isDayTheme ? .light : .dark)
        .onAppear {
            if let savedSection = UserDefaults.standard.string(forKey: "desktopClientSection"),
               let restored = Section(rawValue: savedSection) {
                section = restored
            }
            if selectedFundCode == nil {
                selectedFundCode = model.rows.first?.holding.code
            }
            if selectedReviewDate == nil {
                selectedReviewDate = model.dailyPortfolioBriefs.last?.date
                    ?? model.dailyReviews.last?.date
            }
            if selectedRecommendationCode == nil {
                selectedRecommendationCode = model.recommendationSnapshot?.candidates.first?.code
            }
            if ProcessInfo.processInfo.environment["FUNDNOTCH_INDEX_POPOVER_PREVIEW"] == "1" {
                Task {
                    try? await Task.sleep(for: .milliseconds(700))
                    showsIndexOverview = true
                }
            }
        }
        .onChange(of: model.recommendationSnapshot?.updatedAt) { _, _ in
            if selectedRecommendationCode == nil ||
                model.recommendationSnapshot?.candidates.contains(where: { $0.code == selectedRecommendationCode }) != true {
                selectedRecommendationCode = model.recommendationSnapshot?.candidates.first?.code
            }
        }
        .onChange(of: section) { _, newValue in
            UserDefaults.standard.set(newValue.rawValue, forKey: "desktopClientSection")
        }
        .animation(.easeOut(duration: 0.14), value: section)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .frame(width: 34, height: 34)
                    .background(sidebarSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("今日基金")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("个人基金工作台")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(mutedText)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 22)

            VStack(spacing: 5) {
                ForEach(Section.allCases) { item in
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            section = item
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.icon)
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 19)
                            Text(item.rawValue)
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            if item == .alerts, model.unreadClientAlertCount > 0 {
                                Text("\(min(model.unreadClientAlertCount, 99))")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 6)
                                    .frame(height: 18)
                                    .background(accentTint, in: Capsule())
                            }
                        }
                        .foregroundStyle(section == item ? primaryText : secondaryText)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 38)
                        .background(
                            section == item
                                ? sidebarSelection
                                : (hoveredSection == item ? sidebarSelection.opacity(0.55) : Color.clear),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        hoveredSection = hovering ? item : nil
                    }
                    .keyboardShortcut(sectionShortcut(item), modifiers: .command)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            VStack(alignment: .leading, spacing: 10) {
                Label(model.dataCompletenessText, systemImage: model.dataComplete ? "checkmark.circle.fill" : "clock.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(model.dataComplete ? lossTint : Color.orange)
                if let updated = model.lastUpdated {
                    Text("更新于 \(timeFormatter.string(from: updated))")
                        .font(.system(size: 10))
                        .foregroundStyle(mutedText)
                }
                Text("盘中为估算，最终以基金公司公布净值为准")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(mutedText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .background(sidebarSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(12)
        }
        .background(sidebarBackground)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(section.rawValue)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(primaryText)
                Text(sectionSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(mutedText)
            }
            Spacer()
            if let warning = model.degradedDataSourceMessage {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.orange)
                    .frame(width: 30, height: 30)
                    .background(raisedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .help(warning)
                    .accessibilityLabel("数据状态异常")
                    .accessibilityHint(warning)
            }
            if let quote = model.shanghaiIndex {
                HStack(spacing: 6) {
                    Text("上证")
                        .foregroundStyle(mutedText)
                    Text(String(format: "%.2f", quote.price))
                    Text(signedPercent(quote.changePercent))
                        .foregroundStyle(quote.changePercent >= 0 ? gainTint : lossTint)
                }
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(raisedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onHover { hovering in
                    indexChipHovered = hovering
                    updateIndexHoverVisibility()
                }
                .overlay(alignment: .topTrailing) {
                    if showsIndexOverview {
                        indexOverviewCard(quote)
                            .offset(y: 36)
                            .onHover { hovering in
                                indexCardHovered = hovering
                                updateIndexHoverVisibility()
                            }
                            .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .topTrailing)))
                    }
                }
                .zIndex(20)
            }
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    section = .alerts
                    model.dismissActiveClientAlert()
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: model.unreadClientAlertCount > 0 ? "bell.fill" : "bell")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(raisedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    if model.unreadClientAlertCount > 0 {
                        Text("\(min(model.unreadClientAlertCount, 9))")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(minWidth: 13, minHeight: 13)
                            .background(accentTint, in: Circle())
                            .offset(x: 4, y: -4)
                    }
                }
            }
            .buttonStyle(.plain)
            .help(model.unreadClientAlertCount > 0 ? "\(model.unreadClientAlertCount) 条未读提醒" : "暂无未读提醒")

            Button {
                model.load()
            } label: {
                Image(systemName: model.isRefreshing ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(raisedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(model.isRefreshing)
            .keyboardShortcut("r", modifiers: .command)
            .help("刷新数据")

            Button {
                panelTheme = isDayTheme ? "dark" : "day"
            } label: {
                Image(systemName: isDayTheme ? "moon.fill" : "sun.max.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(raisedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(isDayTheme ? "切换夜间模式" : "切换白天模式")
        }
        .foregroundStyle(secondaryText)
        .padding(.horizontal, 22)
        .frame(height: 68)
        .background(background)
        .zIndex(20)
    }

    private func updateIndexHoverVisibility() {
        indexHoverDismissTask?.cancel()
        if indexChipHovered || indexCardHovered {
            withAnimation(.easeOut(duration: 0.14)) {
                showsIndexOverview = true
            }
        } else if ProcessInfo.processInfo.environment["FUNDNOTCH_INDEX_POPOVER_PREVIEW"] == "1" {
            return
        } else {
            indexHoverDismissTask = Task {
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    withAnimation(.easeOut(duration: 0.12)) {
                        showsIndexOverview = false
                    }
                }
            }
        }
    }

    private func indexOverviewCard(_ quote: MarketIndexQuote) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("上证指数")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("近 60 个交易日 · 日 K")
                        .font(.system(size: 10))
                        .foregroundStyle(mutedText)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text(String(format: "%.2f", quote.price))
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(primaryText)
                    Text(signedPercent(quote.changePercent))
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(quote.changePercent >= 0 ? gainTint : lossTint)
                }
            }
            .padding(.bottom, 14)

            Group {
                if model.shanghaiIndexCandles.isEmpty {
                    HStack {
                        Spacer()
                        VStack(spacing: 7) {
                            Image(systemName: "chart.xyaxis.line")
                                .font(.system(size: 17))
                            Text("K 线暂不可用")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(mutedText)
                        Spacer()
                    }
                } else {
                    MarketIndexCandlestickChart(
                        candles: model.shanghaiIndexCandles,
                        gainColor: gainTint,
                        lossColor: lossTint,
                        gridColor: line,
                        labelColor: mutedText
                    )
                }
            }
            .frame(height: 244)
            .padding(.horizontal, 10)
            .background(raisedSurface.opacity(isDayTheme ? 0.62 : 0.72), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("沪深A股净流入估算")
                        .font(.system(size: 10))
                        .foregroundStyle(mutedText)
                    if let flow = model.shanghaiMarketFundFlow {
                        Text(signedFlow(flow.marketNetInflow))
                            .font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(flow.marketNetInflow >= 0 ? gainTint : lossTint)
                        Text("沪深市场合计 · 不含北交所")
                            .font(.system(size: 9.5))
                            .foregroundStyle(mutedText)
                    } else {
                        Text("暂不可用")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(secondaryText)
                    }
                }
                Spacer()
                if let flow = model.shanghaiMarketFundFlow {
                    VStack(alignment: .trailing, spacing: 4) {
                        HStack(spacing: 9) {
                            Text("沪市 \(signedFlow(flow.shanghaiNetInflow))")
                            Text("深市 \(signedFlow(flow.shenzhenNetInflow))")
                        }
                        .font(.system(size: 9.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(secondaryText)
                        Text("\(flow.source) · \(recordTimeFormatter.string(from: flow.updatedAt)) 更新")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(secondaryText)
                        Text("主动买卖方向估算 · 非交易所官方")
                            .font(.system(size: 9.5))
                            .foregroundStyle(mutedText)
                    }
                } else {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("新浪 Level-1")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(secondaryText)
                        Text("主动买卖方向估算 · 非交易所官方")
                            .font(.system(size: 9.5))
                            .foregroundStyle(mutedText)
                    }
                }
            }
            .padding(.top, 13)
        }
        .padding(16)
        .frame(width: 520)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(line, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(isDayTheme ? 0.11 : 0.30), radius: 20, y: 10)
    }

    private func signedFlow(_ value: Double) -> String {
        let amountYi = value / 100_000_000
        let prefix = amountYi > 0 ? "+" : ""
        return "\(prefix)\(String(format: "%.2f", amountYi))亿"
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GeometryReader { proxy in
                    HStack(spacing: overviewGridSpacing) {
                        heroCard
                            .frame(width: max(0, proxy.size.width - overviewSideColumnWidth - overviewGridSpacing))
                        VStack(spacing: 12) {
                            metricCard(
                                title: "持有收益",
                                value: signedMoney(model.holdingProfit),
                                subtitle: "\(model.rows.count) 只基金",
                                tint: model.holdingProfit >= 0 ? gainTint : lossTint,
                                icon: "wallet.pass"
                            )
                            metricCard(
                                title: "平均估值",
                                value: signedPercent(averageEstimatePercent),
                                subtitle: "持仓加权",
                                tint: averageEstimatePercent >= 0 ? gainTint : lossTint,
                                icon: "waveform.path.ecg"
                            )
                        }
                        .frame(width: overviewSideColumnWidth)
                    }
                }
                .frame(height: 166)
                .frame(maxWidth: .infinity)

                HStack(alignment: .top, spacing: overviewGridSpacing) {
                    dailySummaryCard
                        .frame(maxWidth: .infinity)
                    validationSnapshot
                        .frame(width: overviewSideColumnWidth)
                }
                .frame(maxWidth: .infinity)

                sectionHeader("持仓基金", subtitle: "点击进入原因、组合影响与风险")
                VStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        Button {
                            selectedFundCode = row.holding.code
                            section = .funds
                        } label: {
                            overviewFundRow(row)
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            hoveredFundCode = hovering ? row.holding.code : nil
                        }
                        if row.id != model.rows.last?.id {
                            Divider().overlay(line)
                        }
                    }
                }
                .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(line, lineWidth: 1))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(22)
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("今日组合收益")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(secondaryText)
            Spacer()
            Text(model.hasAnyEstimate ? signedMoney(model.todayProfit) : "--")
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(model.todayProfit >= 0 ? gainTint : lossTint)
            Text("账户资产 \(money(model.totalAssets))")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(mutedText)
                .padding(.top, 5)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 166, alignment: .topLeading)
        .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func metricCard(
        title: String,
        value: String,
        subtitle: String,
        tint: Color,
        icon: String
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(secondaryText)
                .frame(width: 32, height: 32)
                .background(raisedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(mutedText)
                Text(value)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(mutedText)
            }
            Spacer()
        }
        .padding(13)
        .frame(height: 77)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(line, lineWidth: 1))
    }

    private var dailySummaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("今日小结")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(primaryText)
                Spacer()
                Text(summaryTimestamp)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(mutedText)
            }

            Text(compactSummaryHeadline)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(primaryText)

            HStack(spacing: 10) {
                if let strongest = dominantFundRow {
                    summaryInsightTile(
                        label: strongest.todayProfit >= 0 ? "主要贡献" : "主要拖累",
                        title: shortName(strongest.holding.name),
                        value: signedMoney(strongest.todayProfit),
                        detail: "占组合波动 \(percent(dominantFundMovementShare))",
                        tint: strongest.todayProfit >= 0 ? gainTint : lossTint,
                        icon: strongest.todayProfit >= 0 ? "arrow.up.right" : "arrow.down.right"
                    )
                } else {
                    summaryInsightTile(
                        label: "主要贡献",
                        title: "等待今日数据",
                        value: "--",
                        detail: "行情更新后自动生成",
                        tint: secondaryText,
                        icon: "clock"
                    )
                }

                if let impact = dominantDriverImpact {
                    summaryInsightTile(
                        label: "最大股票驱动",
                        title: impact.driver.name,
                        value: signedMoney(impact.amount),
                        detail: "股价 \(signedPercent(impact.driver.changePercent)) · \(shortName(impact.fundName))",
                        tint: impact.amount >= 0 ? gainTint : lossTint,
                        icon: "scope"
                    )
                } else {
                    summaryInsightTile(
                        label: "最大股票驱动",
                        title: "暂无持仓明细",
                        value: "--",
                        detail: "等待可验证行情",
                        tint: secondaryText,
                        icon: "scope"
                    )
                }
            }

            summaryAttentionCallout
        }
        .padding(18)
        .frame(minHeight: 236, alignment: .topLeading)
        .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))
    }

    private var validationSnapshot: some View {
        let report = model.combinedAccuracyReport
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                sectionHeader("估值准不准", subtitle: "盘中自算对比官方净值")
                Spacer()
                Button {
                    section = .validation
                } label: {
                    Text("查看")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accentTint)
                        .padding(.horizontal, 7)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if report.sampleCount > 0 {
                HStack(spacing: 8) {
                    validationMiniMetric("平均误差", percent(report.meanAbsoluteError))
                    validationMiniMetric("方向命中", percent(report.directionHitRate))
                }
                validationChart(samples: report.samples)
                    .frame(height: 60)
                Text("近 \(report.sampleCount) 个有效样本，结果会随官方净值持续更新。")
                    .font(.system(size: 10))
                    .foregroundStyle(mutedText)
            } else {
                Spacer(minLength: 4)
                VStack(spacing: 8) {
                    Image(systemName: "clock.badge.checkmark")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(accentTint.opacity(0.72))
                    Text("等待首个验证样本")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("官方净值公布后自动对比")
                        .font(.system(size: 10))
                        .foregroundStyle(mutedText)
                }
                .frame(maxWidth: .infinity)
                Spacer(minLength: 4)
            }
        }
        .padding(18)
        .frame(minHeight: 236, alignment: .topLeading)
        .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func overviewFundRow(_ row: FundRow) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(row.holding.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                    sourceLabel(row)
                }
                Text("\(row.holding.code) · 持仓 \(money(row.holding.marketValue))")
                    .font(.system(size: 10))
                    .foregroundStyle(mutedText)
            }
            Spacer()
            valuePair("今日", row.hasData ? signedMoney(row.todayProfit) : "--", row.todayProfit)
            valuePair("估值", row.hasData ? signedPercent(row.estimatePercent) : "--", row.estimatePercent)
            valuePair("持有", signedMoney(row.holdingProfit), row.holdingProfit)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(mutedText)
        }
        .padding(.horizontal, 16)
        .frame(height: 64)
        .frame(maxWidth: .infinity)
        .background(hoveredFundCode == row.holding.code ? raisedSurface.opacity(0.50) : Color.clear)
        .contentShape(Rectangle())
    }

    private var fundDetails: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("我的基金")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(mutedText)
                    .padding(.horizontal, 5)
                ForEach(model.rows) { row in
                    Button {
                        selectedFundCode = row.holding.code
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(row.estimatePercent >= 0 ? gainTint : lossTint)
                                .frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.holding.name)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .lineLimit(1)
                                Text(row.hasData ? signedPercent(row.estimatePercent) : "等待数据")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(row.estimatePercent >= 0 ? gainTint : lossTint)
                            }
                            Spacer()
                        }
                        .foregroundStyle(primaryText)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 50)
                        .background(
                            selectedFundCode == row.holding.code
                                ? raisedSurface
                                : (hoveredFundCode == row.holding.code ? raisedSurface.opacity(0.55) : Color.clear),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        hoveredFundCode = hovering ? row.holding.code : nil
                    }
                }
                Spacer()
                Button(action: onManageHoldings) {
                    Label("管理持仓", systemImage: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(raisedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .foregroundStyle(secondaryText)
            }
            .padding(14)
            .frame(width: 230)
            .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))

            if let row = selectedFundRow {
                fundDetailContent(row)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("暂无基金", systemImage: "chart.pie", description: Text("请先添加持仓基金"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(22)
    }

    private var portfolioExposureView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(accentTint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("上证指数用于观察市场温度；每只基金的业绩比较采用其官方指数或类型匹配基准。")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("持仓穿透来自基金定期披露，不等同于基金经理当前实时仓位。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(mutedText)
                    }
                    Spacer()
                    Button {
                        Task { await model.refreshPortfolioIntelligence() }
                    } label: {
                        Label(
                            model.isRefreshingPortfolioIntelligence ? "更新中" : "刷新穿透",
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isRefreshingPortfolioIntelligence)
                }
                .padding(14)
                .background(accentTint.opacity(isDayTheme ? 0.08 : 0.12), in: RoundedRectangle(cornerRadius: 16))

                if let snapshot = model.portfolioIntelligence {
                    intelligenceSummary(snapshot)

                    HStack(alignment: .top, spacing: 14) {
                        VStack(spacing: 14) {
                            intelligenceCard(title: "组合重仓股", subtitle: "已按基金仓位折算到整个组合") {
                                if snapshot.stockExposures.isEmpty {
                                    intelligenceEmpty("暂无可用股票持仓披露")
                                } else {
                                    VStack(spacing: 0) {
                                        ForEach(Array(snapshot.stockExposures.prefix(10).enumerated()), id: \.element.id) { index, item in
                                            intelligenceExposureRow(
                                                rank: index + 1,
                                                name: item.name,
                                                detail: "\(item.fundCount) 只基金 · \(item.code)",
                                                percent: item.portfolioPercent,
                                                amount: item.amount
                                            )
                                            if index < min(snapshot.stockExposures.count, 10) - 1 {
                                                Divider().overlay(line)
                                            }
                                        }
                                    }
                                }
                            }

                            intelligenceCard(title: "基金重合度", subtitle: "两只基金披露重仓股权重的交集") {
                                if snapshot.overlaps.isEmpty {
                                    intelligenceEmpty(model.holdings.count < 2 ? "至少需要两只基金" : "暂无可比较披露")
                                } else {
                                    VStack(spacing: 0) {
                                        ForEach(Array(snapshot.overlaps.prefix(8).enumerated()), id: \.element.id) { index, item in
                                            HStack(spacing: 10) {
                                                VStack(alignment: .leading, spacing: 3) {
                                                    Text("\(shortName(item.firstFundName)) × \(shortName(item.secondFundName))")
                                                        .font(.system(size: 10.5, weight: .semibold))
                                                        .foregroundStyle(primaryText)
                                                        .lineLimit(1)
                                                    Text("\(item.commonStockCount) 只共同重仓股")
                                                        .font(.system(size: 9.5))
                                                        .foregroundStyle(mutedText)
                                                }
                                                Spacer()
                                                Text(String(format: "%.2f%%", item.overlapPercent))
                                                    .font(.system(size: 12, weight: .semibold))
                                                    .monospacedDigit()
                                                    .foregroundStyle(
                                                        item.overlapPercent >= 20 ? Color.orange : secondaryText
                                                    )
                                            }
                                            .padding(.vertical, 9)
                                            if index < min(snapshot.overlaps.count, 8) - 1 {
                                                Divider().overlay(line)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .top)

                        VStack(spacing: 14) {
                            intelligenceCard(title: "行业暴露", subtitle: "按披露重仓股所属行业汇总") {
                            if snapshot.industryExposures.isEmpty {
                                intelligenceEmpty("暂无可用行业分类")
                            } else {
                                VStack(spacing: 11) {
                                    ForEach(snapshot.industryExposures.prefix(10)) { item in
                                        VStack(alignment: .leading, spacing: 5) {
                                            HStack {
                                                Text(item.name)
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(primaryText)
                                                Text("\(item.fundCount) 只基金")
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(mutedText)
                                                Spacer()
                                                Text(String(format: "%.2f%%", item.portfolioPercent))
                                                    .font(.system(size: 10.5, weight: .semibold))
                                                    .monospacedDigit()
                                                    .foregroundStyle(primaryText)
                                            }
                                            GeometryReader { proxy in
                                                ZStack(alignment: .leading) {
                                                    Capsule().fill(raisedSurface)
                                                    Capsule()
                                                        .fill(accentTint)
                                                        .frame(
                                                            width: proxy.size.width *
                                                                min(max(item.portfolioPercent / 30, 0), 1)
                                                        )
                                                }
                                            }
                                            .frame(height: 5)
                                        }
                                    }
                                }
                                }
                            }

                            intelligenceCard(title: "专业基准匹配", subtitle: "优先官方指数，其次解析合同基准") {
                                VStack(spacing: 0) {
                                    ForEach(Array(snapshot.benchmarkProfiles.enumerated()), id: \.element.id) { index, item in
                                        VStack(alignment: .leading, spacing: 5) {
                                            HStack {
                                                Text(shortName(item.fundName))
                                                    .font(.system(size: 10.5, weight: .semibold))
                                                    .foregroundStyle(primaryText)
                                                    .lineLimit(1)
                                                Spacer()
                                                Text(item.matchSource.title)
                                                    .font(.system(size: 8.5, weight: .semibold))
                                                    .foregroundStyle(
                                                        item.matchSource == .fallback ? Color.orange : accentTint
                                                    )
                                                    .padding(.horizontal, 7)
                                                    .frame(height: 19)
                                                    .background(raisedSurface, in: Capsule())
                                            }
                                            Text(item.matchedBenchmarkName)
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundStyle(primaryText)
                                            if !item.officialBenchmark.isEmpty {
                                                Text(item.officialBenchmark)
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(mutedText)
                                                    .lineLimit(2)
                                            }
                                        }
                                        .padding(.vertical, 9)
                                        if index < snapshot.benchmarkProfiles.count - 1 {
                                            Divider().overlay(line)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }

                    HStack {
                        Text("披露日期：\(snapshot.disclosureDates.isEmpty ? "未知" : snapshot.disclosureDates.joined(separator: "、"))")
                        Spacer()
                        Text("刷新于 \(recordTimeFormatter.string(from: snapshot.updatedAt))")
                    }
                    .font(.system(size: 9.5))
                    .foregroundStyle(mutedText)

                    if !snapshot.warnings.isEmpty {
                        Text(snapshot.warnings.prefix(3).joined(separator: "；"))
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.orange)
                    }
                } else if model.isRefreshingPortfolioIntelligence {
                    ProgressView("正在读取基金披露持仓与官方基准…")
                        .frame(maxWidth: .infinity, minHeight: 280)
                } else {
                    intelligenceEmpty("尚未生成持仓穿透，点击“刷新穿透”开始")
                        .frame(maxWidth: .infinity, minHeight: 280)
                }
            }
            .padding(22)
        }
    }

    private func intelligenceSummary(_ snapshot: PortfolioIntelligenceSnapshot) -> some View {
        let topStock = snapshot.stockExposures.first
        let topIndustry = snapshot.industryExposures.first
        let maxOverlap = snapshot.overlaps.first
        return HStack(spacing: 12) {
            intelligenceMetric(
                "披露股票覆盖",
                value: String(format: "%.1f%%", snapshot.disclosedCoveragePercent),
                detail: "占组合总资产",
                icon: "scope"
            )
            intelligenceMetric(
                "第一重仓股",
                value: topStock?.name ?? "--",
                detail: topStock.map { String(format: "%.2f%% · %d只基金", $0.portfolioPercent, $0.fundCount) } ?? "暂无披露",
                icon: "building.2"
            )
            intelligenceMetric(
                "第一行业",
                value: topIndustry?.name ?? "--",
                detail: topIndustry.map { String(format: "%.2f%%", $0.portfolioPercent) } ?? "暂无分类",
                icon: "square.grid.2x2"
            )
            intelligenceMetric(
                "最高基金重合",
                value: maxOverlap.map { String(format: "%.2f%%", $0.overlapPercent) } ?? "--",
                detail: maxOverlap.map { "\($0.commonStockCount) 只共同重仓股" } ?? "暂无可比较",
                icon: "circle.grid.cross"
            )
        }
    }

    private func intelligenceMetric(_ title: String, value: String, detail: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icon)
                Text(title)
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(primaryText)
                .lineLimit(1)
            Text(detail)
                .font(.system(size: 9.5))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(line, lineWidth: 1))
    }

    private func intelligenceCard<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(title, subtitle: subtitle)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(surface, in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).stroke(line, lineWidth: 1))
    }

    private func intelligenceExposureRow(
        rank: Int,
        name: String,
        detail: String,
        percent: Double,
        amount: Double
    ) -> some View {
        HStack(spacing: 10) {
            Text("\(rank)")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(mutedText)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(primaryText)
                Text(detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(mutedText)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(String(format: "%.2f%%", percent))
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(primaryText)
                Text(money(amount))
                    .font(.system(size: 9.5))
                    .foregroundStyle(mutedText)
            }
        }
        .padding(.vertical, 8)
    }

    private func intelligenceEmpty(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "square.3.layers.3d.down.right.slash")
                .font(.system(size: 19))
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
        }
        .foregroundStyle(mutedText)
        .frame(maxWidth: .infinity, minHeight: 100)
    }

    private var portfolioBenchmarkView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("组合定制基准")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("按每只基金的官方指数或合同复合基准，再乘以当前持仓权重自动生成。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(mutedText)
                    }
                    Spacer()
                    Button {
                        Task { await model.refreshPortfolioBenchmarkAnalytics() }
                    } label: {
                        Label(
                            model.isRefreshingPortfolioBenchmark ? "更新中" : "刷新基准",
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isRefreshingPortfolioBenchmark)
                }
                .padding(14)
                .background(accentTint.opacity(isDayTheme ? 0.08 : 0.12), in: RoundedRectangle(cornerRadius: 16))

                if let snapshot = model.portfolioBenchmarkAnalytics {
                    HStack(spacing: 12) {
                        portfolioBenchmarkMetric(
                            "组合今日收益率",
                            value: snapshot.portfolioReturnPercent,
                            detail: "按当前持仓金额加权"
                        )
                        portfolioBenchmarkMetric(
                            "定制基准",
                            value: snapshot.customBenchmarkReturnPercent,
                            detail: String(format: "行情覆盖 %.1f%%", snapshot.quoteCoveragePercent)
                        )
                        portfolioBenchmarkMetric(
                            "定制基准超额",
                            value: snapshot.customExcessReturnPercent,
                            detail: "组合 − 专业定制基准"
                        )
                        portfolioBenchmarkMetric(
                            "沪深300超额",
                            value: snapshot.broadExcessReturnPercent,
                            detail: "组合 − 通用宽基"
                        )
                    }

                    HStack(alignment: .top, spacing: 14) {
                        intelligenceCard(title: "基准构成", subtitle: "随持仓和基金合同自动调整") {
                            VStack(spacing: 0) {
                                ForEach(Array(snapshot.configuration.components.enumerated()), id: \.element.id) { index, item in
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Text(item.name)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(primaryText)
                                                .lineLimit(1)
                                            Spacer()
                                            Text(String(format: "%.1f%%", item.weightPercent))
                                                .font(.system(size: 11, weight: .semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(primaryText)
                                        }
                                        HStack(spacing: 5) {
                                            Text(item.assetClass.title)
                                            if let proxy = item.quoteProxyName {
                                                Text("· 行情代理：\(proxy)")
                                                    .foregroundStyle(Color.orange)
                                            }
                                        }
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(mutedText)
                                    }
                                    .padding(.vertical, 9)
                                    if index < snapshot.configuration.components.count - 1 {
                                        Divider().overlay(line)
                                    }
                                }
                            }
                        }

                        intelligenceCard(title: "当日基准贡献", subtitle: "权重 × 对应指数涨跌") {
                            VStack(spacing: 0) {
                                ForEach(Array(snapshot.dailyChanges.enumerated()), id: \.element.id) { index, item in
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.name)
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(primaryText)
                                                .lineLimit(1)
                                            Text(String(format: "权重 %.1f%%%@", item.weightPercent, item.isProxy ? " · 代理行情" : ""))
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(mutedText)
                                        }
                                        Spacer()
                                        Text(signedPercent(item.changePercent))
                                            .font(.system(size: 11, weight: .semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(item.changePercent >= 0 ? gainTint : lossTint)
                                    }
                                    .padding(.vertical, 9)
                                    if index < snapshot.dailyChanges.count - 1 {
                                        Divider().overlay(line)
                                    }
                                }
                            }
                        }
                    }

                    sectionHeader("压力测试", subtitle: "固定冲击情景 × 组合基准资产暴露；不是收益预测")
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(snapshot.stressResults) { result in
                            VStack(alignment: .leading, spacing: 9) {
                                HStack {
                                    Text(result.name)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(primaryText)
                                    Spacer()
                                    Text(signedPercent(result.portfolioChangePercent))
                                        .font(.system(size: 13, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(
                                            result.portfolioChangePercent >= 0 ? gainTint : lossTint
                                        )
                                }
                                Text(result.summary)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(mutedText)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(signedMoney(result.estimatedAssetChange))
                                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(
                                        result.estimatedAssetChange >= 0 ? gainTint : lossTint
                                    )
                                if let driver = result.contributions.first {
                                    Text(
                                        "最大影响：\(driver.assetClass.title) " +
                                        String(format: "%.2f%%", driver.contributionPercent)
                                    )
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(secondaryText)
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
                            .background(surface, in: RoundedRectangle(cornerRadius: 17))
                            .overlay(RoundedRectangle(cornerRadius: 17).stroke(line, lineWidth: 1))
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(snapshot.warnings, id: \.self) { warning in
                            Label(warning, systemImage: "exclamationmark.triangle.fill")
                        }
                        Text("压力结果只衡量设定冲击下的静态资产变化，未计入基金经理调仓、汇率和相关性变化。")
                    }
                    .font(.system(size: 9.5))
                    .foregroundStyle(mutedText)
                } else if model.isRefreshingPortfolioBenchmark {
                    ProgressView("正在生成组合定制基准…")
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    intelligenceEmpty("请先刷新“持仓穿透”，再生成组合基准")
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
            }
            .padding(22)
        }
    }

    private func portfolioBenchmarkMetric(
        _ title: String,
        value: Double?,
        detail: String
    ) -> some View {
        let resolved = value ?? 0
        return VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(mutedText)
            Text(value.map(signedPercent) ?? "--")
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(value == nil ? secondaryText : (resolved >= 0 ? gainTint : lossTint))
            Text(detail)
                .font(.system(size: 9.5))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(line, lineWidth: 1))
    }

    private func fundDetailContent(_ row: FundRow) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(row.holding.name)
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(primaryText)
                            sourceLabel(row)
                        }
                        Text("\(row.holding.code) · 持仓 \(money(row.holding.marketValue))")
                            .font(.system(size: 11))
                            .foregroundStyle(mutedText)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(row.hasData ? signedPercent(row.estimatePercent) : "--")
                            .font(.system(size: 28, weight: .semibold, design: .rounded))
                            .foregroundStyle(row.estimatePercent >= 0 ? gainTint : lossTint)
                            .monospacedDigit()
                        Text("今日 \(row.hasData ? signedMoney(row.todayProfit) : "--")")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(mutedText)
                    }
                }
                .padding(18)
                .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))

                HStack(spacing: 12) {
                    detailMetric("持有收益", signedMoney(row.holdingProfit), row.holdingProfit)
                    detailMetric("持有收益率", signedPercent(row.holdingReturnPercent), row.holdingReturnPercent)
                    detailMetric("组合占比", percent(portfolioExposure(row)), portfolioExposure(row))
                }

                fundComparisonSection(row)

                sectionHeader("今日主要驱动", subtitle: "按披露持仓权重 × 股票实时涨跌估算")
                VStack(spacing: 0) {
                    let drivers = Array((row.estimate?.drivers ?? []).prefix(5))
                    if drivers.isEmpty {
                        HStack {
                            Image(systemName: "clock")
                            Text("暂无可验证的持仓驱动数据")
                            Spacer()
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(mutedText)
                        .padding(16)
                    } else {
                        ForEach(drivers) { driver in
                            driverRow(driver)
                            if driver.id != drivers.last?.id {
                                Divider().overlay(line)
                            }
                        }
                    }
                }
                .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(line, lineWidth: 1))

                HStack(alignment: .top, spacing: 12) {
                    explanationCard(row)
                    fundAccuracyCard(row)
                }
            }
        }
    }

    @ViewBuilder
    private func fundComparisonSection(_ row: FundRow) -> some View {
        let comparison = model.fundComparisonSnapshot?.items.first {
            $0.code == row.holding.code
        }
        let alternatives = model.fundComparisonSnapshot?.alternatives.filter {
            $0.sourceFundCode == row.holding.code
        } ?? []
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionHeader("横向比较与替代研究", subtitle: "历史净值同口径比较，替代候选仅作研究入口")
                Spacer()
                if model.isRefreshingFundComparison {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button {
                        Task { await model.refreshFundComparisonIfNeeded(force: true) }
                    } label: {
                        Label("刷新比较", systemImage: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 7)
                            .frame(height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accentTint)
                }
            }

            if let metrics = comparison?.performance {
                HStack(spacing: 8) {
                    comparisonMetric("近1月", metrics.oneMonthReturn, style: .returnValue)
                    comparisonMetric("近3月", metrics.threeMonthReturn, style: .returnValue)
                    comparisonMetric("近6月", metrics.sixMonthReturn, style: .returnValue)
                    comparisonMetric("近1年", metrics.oneYearReturn, style: .returnValue)
                    comparisonMetric("年化波动", metrics.annualizedVolatility, style: .risk)
                    comparisonMetric("最大回撤", metrics.maximumDrawdown, style: .risk)
                }
                HStack {
                    Text("专业基准：\(comparison?.benchmarkName ?? "暂无")")
                    Spacer()
                    Text("\(metrics.sampleCount) 个净值样本 · 截至 \(metrics.dataThroughDate)")
                }
                .font(.system(size: 9))
                .foregroundStyle(mutedText)
            } else if model.isRefreshingFundComparison {
                Text("正在读取历史净值并计算收益、波动与回撤…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(mutedText)
                    .frame(maxWidth: .infinity, minHeight: 58, alignment: .center)
            } else {
                Text(model.fundComparisonError ?? "历史净值覆盖不足，暂时无法生成同口径比较。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.orange)
                    .frame(maxWidth: .infinity, minHeight: 58, alignment: .center)
            }

            if !alternatives.isEmpty {
                VStack(spacing: 8) {
                    ForEach(alternatives) { alternative in
                        fundAlternativeRow(alternative)
                    }
                }
            } else if comparison != nil, !model.isRefreshingFundComparison {
                Text("当前基金名称和合同基准暂未匹配到足够明确的指数化替代候选。")
                    .font(.system(size: 9.5))
                    .foregroundStyle(mutedText)
            }

            Text("替代候选不比较申赎费、税费、跟踪误差、基金经理主动能力或你的持有期限；匹配分只表示名称与合同基准的语义接近度，不代表推荐强度。")
                .font(.system(size: 8.8))
                .foregroundStyle(mutedText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(line, lineWidth: 1))
    }

    private enum ComparisonMetricStyle {
        case returnValue
        case risk
    }

    private func comparisonMetric(
        _ title: String,
        _ value: Double?,
        style: ComparisonMetricStyle
    ) -> some View {
        let tint: Color
        if let value {
            switch style {
            case .returnValue:
                tint = value >= 0 ? gainTint : lossTint
            case .risk:
                tint = value < 0 ? lossTint : secondaryText
            }
        } else {
            tint = mutedText
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 8.5))
                .foregroundStyle(mutedText)
            Text(value.map(signedPercent) ?? "--")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .background(raisedSurface.opacity(0.62), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func fundAlternativeRow(_ alternative: FundAlternativeAnalysis) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(alternative.candidateName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text(alternative.candidateCode)
                        .font(.system(size: 8.8, weight: .medium))
                        .foregroundStyle(mutedText)
                    Text(String(format: "匹配 %.0f", alternative.matchScore))
                        .font(.system(size: 8.3, weight: .bold))
                        .foregroundStyle(accentTint)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(accentTint.opacity(0.10), in: Capsule())
                }
                Text("\(alternative.matchReason) · \(alternative.coverageNote)")
                    .font(.system(size: 9))
                    .foregroundStyle(mutedText)
                Text(alternative.comparisonNotes.joined(separator: "；"))
                    .font(.system(size: 9.3, weight: .medium))
                    .foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            VStack(alignment: .trailing, spacing: 4) {
                Text("近3月")
                    .font(.system(size: 8.5))
                    .foregroundStyle(mutedText)
                Text(alternative.performance?.threeMonthReturn.map(signedPercent) ?? "--")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(
                        (alternative.performance?.threeMonthReturn ?? 0) >= 0 ? gainTint : lossTint
                    )
                    .monospacedDigit()
            }
            .frame(width: 64, alignment: .trailing)
        }
        .padding(11)
        .background(raisedSurface.opacity(0.48), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var recommendations: some View {
        Group {
            if let snapshot = model.recommendationSnapshot, !snapshot.candidates.isEmpty {
                HStack(spacing: 14) {
                    recommendationList(snapshot)
                        .frame(width: 286)
                    if let candidate = selectedRecommendation {
                        recommendationDetail(candidate, snapshot: snapshot)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .padding(22)
            } else {
                VStack(spacing: 12) {
                    if model.isRefreshingRecommendations {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在计算今日主线候选")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("读取28只主题ETF的行情与近45个交易日数据")
                            .font(.system(size: 10.5))
                            .foregroundStyle(mutedText)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(accentTint)
                        Text("暂时无法生成候选榜")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text(model.recommendationError ?? "行情源尚未返回足够数据")
                            .font(.system(size: 10.5))
                            .foregroundStyle(mutedText)
                        Button {
                            Task { await model.refreshRecommendationsIfNeeded(force: true) }
                        } label: {
                            Text("重新获取")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(accentTint)
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .background(
                                    raisedSurface,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func recommendationList(_ snapshot: MainlineRecommendationSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("今日 TOP10")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("\(snapshot.universeCount) 只主题ETF中筛选")
                        .font(.system(size: 9.5))
                        .foregroundStyle(mutedText)
                }
                Spacer()
                if model.isRefreshingRecommendations {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Button {
                        Task { await model.refreshRecommendationsIfNeeded(force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .background(raisedSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(secondaryText)
                    .help("重新计算主线候选")
                }
            }

            ScrollView {
                VStack(spacing: 5) {
                    ForEach(snapshot.candidates) { candidate in
                        Button {
                            selectedRecommendationCode = candidate.code
                        } label: {
                            HStack(spacing: 10) {
                                Text(String(format: "%02d", candidate.rank))
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(candidate.rank <= 3 ? accentTint : mutedText)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(candidate.theme)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(primaryText)
                                        .lineLimit(1)
                                    Text("\(candidate.code) · 今日 \(signedPercent(candidate.todayReturn))")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(candidate.todayReturn >= 0 ? gainTint : lossTint)
                                }
                                Spacer()
                                Text(String(format: "%.1f", candidate.score))
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(primaryText)
                                    .monospacedDigit()
                            }
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(
                                selectedRecommendationCode == candidate.code ? raisedSurface : Color.clear,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(snapshot.sourceStatus)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(mutedText)
                    .lineLimit(2)
                Text("更新于 \(timeFormatter.string(from: snapshot.updatedAt))")
                    .font(.system(size: 9))
                    .foregroundStyle(mutedText)
            }
        }
        .padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func recommendationDetail(
        _ candidate: MainlineETFRecommendation,
        snapshot: MainlineRecommendationSnapshot
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 7) {
                            Text(candidate.theme)
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(primaryText)
                            let tier = recommendationTier(candidate)
                            Text(tier.title)
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(tier.tint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(tier.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        Text("\(candidate.name) · \(candidate.code)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(mutedText)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(String(format: "%.1f", candidate.score))
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                            .foregroundStyle(primaryText)
                            .monospacedDigit()
                        Text("综合评分 · 第 \(candidate.rank) 名")
                            .font(.system(size: 10))
                            .foregroundStyle(mutedText)
                    }
                }
                .padding(18)
                .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))

                HStack(spacing: 10) {
                    recommendationMetric("今日", signedPercent(candidate.todayReturn), candidate.todayReturn)
                    recommendationMetric("近5日", signedPercent(candidate.fiveDayReturn), candidate.fiveDayReturn)
                    recommendationMetric("近20日", signedPercent(candidate.twentyDayReturn), candidate.twentyDayReturn)
                    recommendationMetric("成交额", recommendationAmount(candidate.amountWan), nil)
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionHeader("近20日路径", subtitle: "前复权收盘价，仅用于观察趋势")
                        Spacer()
                        Text(String(format: "¥%.3f", candidate.price))
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(primaryText)
                            .monospacedDigit()
                    }
                    recommendationSparkline(candidate.recentCloses)
                        .frame(height: 82)
                }
                .padding(16)
                .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(line, lineWidth: 1))

                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader("为什么进入候选", subtitle: "行情、趋势与成交；板块数据可用时交叉验证")
                    ForEach(Array(candidate.reasons.enumerated()), id: \.offset) { index, reason in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(index + 1)")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(accentTint)
                                .frame(width: 22, height: 22)
                                .background(accentTint.opacity(0.10), in: Circle())
                            Text(reason)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                        }
                    }
                }
                .padding(16)
                .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(line, lineWidth: 1))

                HStack(alignment: .top, spacing: 10) {
                    recommendationNoteCard(
                        title: "主要风险",
                        text: candidate.risk,
                        icon: "exclamationmark.triangle",
                        tint: Color.orange
                    )
                    recommendationNoteCard(
                        title: "判断失效",
                        text: candidate.invalidation,
                        icon: "xmark.circle",
                        tint: lossTint
                    )
                }

                HStack(spacing: 7) {
                    Image(systemName: "info.circle")
                    Text("候选榜用于研究优先级，不构成个性化买入建议；评分不包含你的风险承受能力、仓位与交易成本。")
                    Spacer()
                }
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(mutedText)
                .padding(.horizontal, 2)
            }
        }
    }

    private func recommendationMetric(_ title: String, _ value: String, _ rawValue: Double?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(rawValue.map { $0 >= 0 ? gainTint : lossTint } ?? primaryText)
                .monospacedDigit()
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func recommendationSparkline(_ values: [Double]) -> some View {
        GeometryReader { proxy in
            let minimum = values.min() ?? 0
            let maximum = values.max() ?? 1
            let span = max(maximum - minimum, 0.0001)
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(raisedSurface.opacity(0.55))
                Path { path in
                    let rect = proxy.frame(in: .local).insetBy(dx: 12, dy: 12)
                    for (index, value) in values.enumerated() {
                        let x = rect.minX + rect.width * CGFloat(index) / CGFloat(max(values.count - 1, 1))
                        let y = rect.maxY - rect.height * CGFloat((value - minimum) / span)
                        if index == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(
                    (values.last ?? 0) >= (values.first ?? 0) ? gainTint : lossTint,
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }

    private func recommendationNoteCard(
        title: String,
        text: String,
        icon: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(tint.opacity(isDayTheme ? 0.055 : 0.075), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(tint.opacity(0.12), lineWidth: 0.5))
    }

    private var recommendationReview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("推荐结果有没有用")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("按真实推荐价格追踪后续收益，并与沪深300同期比较")
                            .font(.system(size: 10.5))
                            .foregroundStyle(mutedText)
                    }
                    Spacer()
                    if model.isRefreshingRecommendationPerformance {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button {
                            Task { await model.refreshRecommendationPerformanceIfNeeded(force: true) }
                        } label: {
                            Label("更新验证", systemImage: "arrow.clockwise")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .background(raisedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(secondaryText)
                    }
                }

                HStack(spacing: 10) {
                    recommendationReviewMetric(
                        title: "已记录",
                        value: "\(model.recommendationHistory.count) 天",
                        detail: "每日 TOP10 快照",
                        tint: primaryText
                    )
                    recommendationReviewMetric(
                        title: "成熟样本",
                        value: "\(selectedHorizonEvaluations.count)",
                        detail: "推荐后 \(selectedRecommendationHorizon) 日",
                        tint: primaryText
                    )
                    recommendationReviewMetric(
                        title: "正收益率",
                        value: recommendationReviewRate(
                            selectedHorizonEvaluations.filter { $0.returnPercent > 0 }.count,
                            total: selectedHorizonEvaluations.count
                        ),
                        detail: "不等同于跑赢基准",
                        tint: gainTint
                    )
                    recommendationReviewMetric(
                        title: "平均超额",
                        value: recommendationReviewAverageExcess,
                        detail: "相对沪深300",
                        tint: recommendationReviewAverageExcessValue >= 0 ? gainTint : lossTint
                    )
                    recommendationReviewMetric(
                        title: "最大回撤",
                        value: recommendationReviewMaximumDrawdown,
                        detail: "成熟样本内最差",
                        tint: recommendationReviewMaximumDrawdownValue < 0 ? lossTint : primaryText
                    )
                }

                HStack(spacing: 7) {
                    Text("观察窗口")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(mutedText)
                    ForEach([1, 3, 5, 10, 20], id: \.self) { horizon in
                        Button {
                            selectedRecommendationHorizon = horizon
                        } label: {
                            Text("\(horizon)日")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(
                                    selectedRecommendationHorizon == horizon ? primaryText : mutedText
                                )
                                .padding(.horizontal, 11)
                                .frame(height: 29)
                                .background(
                                    selectedRecommendationHorizon == horizon ? raisedSurface : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Text("胜率与超额均在样本到期后计算")
                        .font(.system(size: 9.5))
                        .foregroundStyle(mutedText)
                }
                .padding(.horizontal, 3)

                if selectedHorizonEvaluations.isEmpty {
                    recommendationReviewEmptyState
                } else {
                    recommendationReviewTable
                }

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                    Text("基准为沪深300；收益从推荐时记录价格计算至第 \(selectedRecommendationHorizon) 个后续交易日收盘。价格失效仅检验“连续两日收盘低于20日均线”，暂不包含板块资金条件。")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(mutedText)
                .padding(14)
                .background(raisedSurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(22)
        }
    }

    private func recommendationReviewMetric(
        title: String,
        value: String,
        detail: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
            Text(detail)
                .font(.system(size: 9))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 86, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(line, lineWidth: 1))
    }

    private var recommendationReviewEmptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(accentTint.opacity(0.78))
            Text("正在积累真实样本")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(primaryText)
            Text(recommendationReviewEmptyText)
                .font(.system(size: 10.5))
                .foregroundStyle(mutedText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let error = model.recommendationPerformanceError {
                Text(error)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.orange)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 250)
        .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))
    }

    private var recommendationReviewTable: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                recommendationReviewColumn("推荐日", width: 74, alignment: .leading)
                recommendationReviewColumn("候选", width: nil, alignment: .leading)
                recommendationReviewColumn("排名", width: 42, alignment: .trailing)
                recommendationReviewColumn("收益", width: 70, alignment: .trailing)
                recommendationReviewColumn("超额", width: 70, alignment: .trailing)
                recommendationReviewColumn("回撤", width: 70, alignment: .trailing)
                recommendationReviewColumn("验证", width: 64, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .frame(height: 34)

            Divider().overlay(line)

            ForEach(Array(selectedHorizonEvaluations.prefix(60))) { evaluation in
                HStack(spacing: 10) {
                    Text(compactRecommendationDate(evaluation.marketDate))
                        .frame(width: 74, alignment: .leading)
                        .foregroundStyle(mutedText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(evaluation.theme)
                            .fontWeight(.semibold)
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                        Text("\(evaluation.code) · 至 \(compactRecommendationDate(evaluation.targetDate))")
                            .font(.system(size: 8.5))
                            .foregroundStyle(mutedText)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text("#\(evaluation.rank)")
                        .frame(width: 42, alignment: .trailing)
                        .foregroundStyle(mutedText)
                    Text(signedPercent(evaluation.returnPercent))
                        .frame(width: 70, alignment: .trailing)
                        .foregroundStyle(evaluation.returnPercent >= 0 ? gainTint : lossTint)
                    Text(signedPercent(evaluation.excessReturnPercent))
                        .frame(width: 70, alignment: .trailing)
                        .foregroundStyle(evaluation.excessReturnPercent >= 0 ? gainTint : lossTint)
                    Text(signedPercent(evaluation.maximumDrawdownPercent))
                        .frame(width: 70, alignment: .trailing)
                        .foregroundStyle(evaluation.maximumDrawdownPercent < 0 ? lossTint : mutedText)
                    Text(recommendationEvaluationStatus(evaluation))
                        .font(.system(size: 9.5, weight: .semibold))
                        .frame(width: 64, alignment: .trailing)
                        .foregroundStyle(recommendationEvaluationTint(evaluation))
                }
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .padding(.horizontal, 14)
                .frame(height: 48)
                Divider().overlay(line.opacity(0.75))
            }
        }
        .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder
    private func recommendationReviewColumn(
        _ text: String,
        width: CGFloat?,
        alignment: Alignment
    ) -> some View {
        let label = Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(mutedText)
        if let width {
            label.frame(width: width, alignment: alignment)
        } else {
            label.frame(maxWidth: .infinity, alignment: alignment)
        }
    }

    private var selectedHorizonEvaluations: [RecommendationEvaluation] {
        (model.recommendationPerformance?.evaluations ?? [])
            .filter { $0.horizon == selectedRecommendationHorizon }
            .sorted {
                if $0.marketDate != $1.marketDate { return $0.marketDate > $1.marketDate }
                return $0.rank < $1.rank
            }
    }

    private var recommendationReviewAverageExcessValue: Double {
        guard !selectedHorizonEvaluations.isEmpty else { return 0 }
        return selectedHorizonEvaluations.reduce(0) { $0 + $1.excessReturnPercent } /
            Double(selectedHorizonEvaluations.count)
    }

    private var recommendationReviewAverageExcess: String {
        selectedHorizonEvaluations.isEmpty
            ? "--"
            : signedPercent(recommendationReviewAverageExcessValue)
    }

    private var recommendationReviewMaximumDrawdownValue: Double {
        selectedHorizonEvaluations.map(\.maximumDrawdownPercent).min() ?? 0
    }

    private var recommendationReviewMaximumDrawdown: String {
        selectedHorizonEvaluations.isEmpty
            ? "--"
            : signedPercent(recommendationReviewMaximumDrawdownValue)
    }

    private var recommendationReviewEmptyText: String {
        guard !model.recommendationHistory.isEmpty else {
            return "生成首个 TOP10 后会从当天开始记录，不会补造历史推荐。"
        }
        return "已保存 \(model.recommendationHistory.count) 个交易日的 TOP10。第 \(selectedRecommendationHorizon) 个后续交易日收盘后，将自动生成这一观察窗口的首批验证结果。"
    }

    private func recommendationReviewRate(_ hits: Int, total: Int) -> String {
        guard total > 0 else { return "--" }
        return String(format: "%.1f%%", Double(hits) / Double(total) * 100)
    }

    private func recommendationEvaluationStatus(_ evaluation: RecommendationEvaluation) -> String {
        if evaluation.priceRuleInvalidated { return "已失效" }
        return evaluation.excessReturnPercent > 0 ? "跑赢" : "未跑赢"
    }

    private func recommendationEvaluationTint(_ evaluation: RecommendationEvaluation) -> Color {
        if evaluation.priceRuleInvalidated { return Color.orange }
        return evaluation.excessReturnPercent > 0 ? gainTint : lossTint
    }

    private func compactRecommendationDate(_ value: String) -> String {
        let digits = value.filter(\.isNumber)
        guard digits.count == 8 else { return value }
        return "\(digits.dropFirst(4).prefix(2))/\(digits.suffix(2))"
    }

    private var selectedRecommendation: MainlineETFRecommendation? {
        guard let candidates = model.recommendationSnapshot?.candidates else { return nil }
        guard let selectedRecommendationCode else { return candidates.first }
        return candidates.first { $0.code == selectedRecommendationCode } ?? candidates.first
    }

    private func recommendationAmount(_ amountWan: Double) -> String {
        amountWan >= 10_000
            ? String(format: "%.2f亿", amountWan / 10_000)
            : String(format: "%.0f万", amountWan)
    }

    private func recommendationTier(
        _ candidate: MainlineETFRecommendation
    ) -> (title: String, tint: Color) {
        if candidate.score >= 75, candidate.fiveDayReturn > 0, candidate.twentyDayReturn > 0 {
            return ("主线候选", gainTint)
        }
        if candidate.score >= 60 {
            return ("观察候选", accentTint)
        }
        return ("相对备选", Color.orange)
    }

    private var filteredClientAlerts: [ClientAlert] {
        switch alertFilter {
        case .all:
            model.clientAlerts
        case .important:
            model.clientAlerts.filter { $0.severity == .important }
        case .unread:
            model.clientAlerts.filter { !$0.isRead }
        }
    }

    private var reviewedClientAlerts: [ClientAlert] {
        model.clientAlerts.filter { $0.feedback == .useful || $0.feedback == .noise }
    }

    private var usefulClientAlertRate: Double? {
        guard !reviewedClientAlerts.isEmpty else { return nil }
        let usefulCount = reviewedClientAlerts.filter { $0.feedback == .useful }.count
        return Double(usefulCount) / Double(reviewedClientAlerts.count) * 100
    }

    private var pendingClientAlertReviews: Int {
        model.clientAlerts.filter { $0.feedback == .watching && $0.outcome == nil }.count
    }

    private var clientAlertsView: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 3) {
                    ForEach(AlertContent.allCases) { content in
                        Button {
                            withAnimation(.easeOut(duration: 0.14)) {
                                alertContent = content
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(content.rawValue)
                                let count = content == .behavior
                                    ? model.unreadClientAlertCount
                                    : model.unreadFundImportantEventCount
                                if count > 0 {
                                    Text("\(count)")
                                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(Color.white)
                                        .padding(.horizontal, 5)
                                        .frame(height: 16)
                                        .background(accentTint, in: Capsule())
                                }
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(alertContent == content ? primaryText : mutedText)
                            .padding(.horizontal, 13)
                            .frame(height: 30)
                            .background(
                                alertContent == content ? surface : Color.clear,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(raisedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 10)

            if alertContent == .behavior {
                clientBehaviorAlertsView
            } else {
                fundImportantEventsView
            }
        }
    }

    private var clientBehaviorAlertsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                clientAlertToolbar

                HStack(spacing: 12) {
                    clientAlertSummaryMetric(
                        title: "未读提醒",
                        value: "\(model.unreadClientAlertCount)",
                        subtitle: model.unreadClientAlertCount == 0 ? "当前没有待处理提醒" : "建议先看重要提醒",
                        tint: model.unreadClientAlertCount > 0 ? accentTint : secondaryText
                    )
                    clientAlertSummaryMetric(
                        title: "反馈有效率",
                        value: usefulClientAlertRate.map { "\(Int($0.rounded()))%" } ?? "--",
                        subtitle: reviewedClientAlerts.isEmpty ? "等待你的首个反馈" : "\(reviewedClientAlerts.count) 条已反馈",
                        tint: usefulClientAlertRate == nil ? secondaryText : accentTint
                    )
                    clientAlertSummaryMetric(
                        title: "待复盘",
                        value: "\(pendingClientAlertReviews)",
                        subtitle: "官方净值到齐后自动验证",
                        tint: pendingClientAlertReviews > 0 ? Color.orange : secondaryText
                    )
                    clientAlertSummaryMetric(
                        title: "通知位置",
                        value: "仅客户端",
                        subtitle: "不会占用灵动岛",
                        tint: lossTint
                    )
                }

                if let status = model.portfolioDisciplineStatus {
                    portfolioDisciplineCard(status)
                }

                if filteredClientAlerts.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: alertFilter == .unread ? "checkmark.circle" : "bell.slash")
                            .font(.system(size: 25, weight: .medium))
                            .foregroundStyle(mutedText)
                        Text(alertFilter == .unread ? "所有提醒都已处理" : "暂时没有异动提醒")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("达到明确阈值后，提醒会出现在这里，不会生成演示事件。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(mutedText)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 240)
                    .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredClientAlerts) { alert in
                            clientAlertRow(alert)
                        }
                    }
                }

                Text("提醒根据盘中估值和公开行情生成，只用于帮助发现需要检查的变化，不构成买卖建议。")
                    .font(.system(size: 9.5))
                    .foregroundStyle(mutedText)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 2)
            }
            .padding(22)
        }
    }

    private var filteredFundImportantEvents: [FundImportantEvent] {
        switch alertFilter {
        case .all:
            model.fundImportantEvents
        case .important:
            model.fundImportantEvents.filter { $0.severity != .attention }
        case .unread:
            model.fundImportantEvents.filter { !$0.isRead }
        }
    }

    private var fundImportantEventsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    clientAlertFilterControl
                    Spacer()
                    if let error = model.fundImportantEventsError {
                        Text(error)
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.orange)
                            .lineLimit(1)
                    }
                    Button {
                        Task { await model.refreshFundImportantEvents() }
                    } label: {
                        Label(
                            model.isRefreshingFundImportantEvents ? "刷新中" : "刷新公告",
                            systemImage: "arrow.clockwise"
                        )
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 7)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(secondaryText)
                    .disabled(model.isRefreshingFundImportantEvents)
                    if model.unreadFundImportantEventCount > 0 {
                        Button {
                            model.markAllFundImportantEventsRead()
                        } label: {
                            Text("全部已读")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(accentTint)
                                .padding(.horizontal, 7)
                                .frame(height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 12) {
                    clientAlertSummaryMetric(
                        title: "未读事件",
                        value: "\(model.unreadFundImportantEventCount)",
                        subtitle: model.unreadFundImportantEventCount == 0 ? "没有新公告" : "仅新公告会标记未读",
                        tint: model.unreadFundImportantEventCount > 0 ? accentTint : secondaryText
                    )
                    clientAlertSummaryMetric(
                        title: "重要事项",
                        value: "\(model.fundImportantEvents.filter { $0.severity != .attention }.count)",
                        subtitle: "清盘、经理、申赎与费率",
                        tint: Color.orange
                    )
                    clientAlertSummaryMetric(
                        title: "公告基金",
                        value: "\(Set(model.fundImportantEvents.map(\.fundCode)).count)",
                        subtitle: "与当前持仓匹配",
                        tint: secondaryText
                    )
                    clientAlertSummaryMetric(
                        title: "数据来源",
                        value: "公开公告",
                        subtitle: "东方财富基金公告",
                        tint: gainTint
                    )
                }

                if filteredFundImportantEvents.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: alertFilter == .unread ? "checkmark.circle" : "doc.text.magnifyingglass")
                            .font(.system(size: 25, weight: .medium))
                            .foregroundStyle(mutedText)
                        Text(alertFilter == .unread ? "所有基金事件都已处理" : "暂无符合条件的重要事件")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("首次同步的历史公告会作为已读基线，之后发现的新公告才会提醒。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(mutedText)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 240)
                    .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredFundImportantEvents) { event in
                            fundImportantEventRow(event)
                        }
                    }
                }

                Text("事件来自基金公开公告并按标题规则筛选；公告可能晚于事项发生时间，不构成投资建议。")
                    .font(.system(size: 9.5))
                    .foregroundStyle(mutedText)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
    }

    private func fundImportantEventRow(_ event: FundImportantEvent) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: fundImportantEventIcon(event.kind))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(fundImportantEventTint(event.severity))
                .frame(width: 34, height: 34)
                .background(
                    fundImportantEventTint(event.severity).opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Text(event.kind.displayName)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(fundImportantEventTint(event.severity))
                    Text("\(event.fundName) · \(event.fundCode)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                    Spacer()
                    if !event.isRead {
                        Circle().fill(accentTint).frame(width: 7, height: 7)
                    }
                    Text(clientAlertTime(event.publishedAt))
                        .font(.system(size: 9.5, design: .rounded))
                        .foregroundStyle(mutedText)
                }
                Text(event.title)
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("\(event.severity.displayName) · \(event.sourceName)")
                        .font(.system(size: 9))
                        .foregroundStyle(mutedText)
                    Spacer()
                    if let url = event.sourceURL {
                        Button {
                            model.markFundImportantEventRead(event.id)
                            NSWorkspace.shared.open(url)
                        } label: {
                            Text("查看原公告")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(accentTint)
                                .padding(.horizontal, 6)
                                .frame(height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if !event.isRead {
                        Button {
                            model.markFundImportantEventRead(event.id)
                        } label: {
                            Text("标为已读")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(secondaryText)
                                .padding(.horizontal, 6)
                                .frame(height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(
            event.isRead ? surface : fundImportantEventTint(event.severity).opacity(0.055),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func fundImportantEventTint(_ severity: FundImportantEventSeverity) -> Color {
        switch severity {
        case .critical: lossTint
        case .important: Color.orange
        case .attention: accentTint
        }
    }

    private func fundImportantEventIcon(_ kind: FundImportantEventKind) -> String {
        switch kind {
        case .contract: "doc.badge.gearshape"
        case .manager: "person.crop.circle.badge.exclamationmark"
        case .tradingRestriction: "arrow.left.arrow.right.circle"
        case .dividend: "banknote"
        case .fee: "percent"
        case .valuation: "scalemass"
        case .periodicReport: "doc.text"
        }
    }

    private var clientAlertToolbar: some View {
        HStack(spacing: 10) {
            clientAlertFilterControl
            Spacer()
            clientAlertProfitMenu
            portfolioDisciplineMenu
            if model.unreadClientAlertCount > 0 {
                Button {
                    model.markAllClientAlertsRead()
                } label: {
                    Text("全部已读")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accentTint)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var clientAlertFilterControl: some View {
        HStack(spacing: 3) {
            ForEach(AlertFilter.allCases) { filter in
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        alertFilter = filter
                    }
                } label: {
                    Text(filter.rawValue)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(alertFilter == filter ? primaryText : mutedText)
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(
                            alertFilter == filter ? surface : Color.clear,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(raisedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var clientAlertProfitMenu: some View {
        Menu {
            ForEach([500.0, 1_000.0, 2_000.0, 5_000.0], id: \.self) { value in
                Button {
                    clientAlertProfitThreshold = value
                } label: {
                    if clientAlertProfitThreshold == value {
                        Label(alertMoneyText(value), systemImage: "checkmark")
                    } else {
                        Text(alertMoneyText(value))
                    }
                }
            }
        } label: {
            Label(
                "收益提醒 \(alertMoneyText(clientAlertProfitThreshold))",
                systemImage: "slider.horizontal.3"
            )
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(secondaryText)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(line, lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var portfolioDisciplineMenu: some View {
        Menu {
            disciplineMenuSection(
                title: "止盈检查线",
                values: [10, 15, 20, 30, 50],
                selected: disciplineTakeProfitPercent
            ) { value in
                applyDisciplineSettings(takeProfit: value)
            }
            disciplineMenuSection(
                title: "高点回撤线",
                values: [3, 5, 8, 10, 15],
                selected: disciplineDrawdownPercent
            ) { value in
                applyDisciplineSettings(drawdown: value)
            }
            disciplineMenuSection(
                title: "单只仓位上限",
                values: [20, 25, 30, 35, 40, 50],
                selected: disciplineMaximumPositionPercent
            ) { value in
                applyDisciplineSettings(maximumPosition: value)
            }
        } label: {
            Label("纪律规则", systemImage: "checklist")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(secondaryText)
                .padding(.horizontal, 11)
                .frame(height: 32)
                .background(surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(line, lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func disciplineMenuSection(
        title: String,
        values: [Double],
        selected: Double,
        action: @escaping (Double) -> Void
    ) -> some View {
        SwiftUI.Section(title) {
            ForEach(values, id: \.self) { value in
                Button {
                    action(value)
                } label: {
                    disciplineMenuLabel("\(Int(value))%", selected: selected == value)
                }
            }
        }
    }

    @ViewBuilder
    private func disciplineMenuLabel(_ title: String, selected: Bool) -> some View {
        if selected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    private func applyDisciplineSettings(
        takeProfit: Double? = nil,
        drawdown: Double? = nil,
        maximumPosition: Double? = nil
    ) {
        let nextTakeProfit = takeProfit ?? disciplineTakeProfitPercent
        let nextDrawdown = drawdown ?? disciplineDrawdownPercent
        let nextMaximumPosition = maximumPosition ?? disciplineMaximumPositionPercent
        disciplineTakeProfitPercent = nextTakeProfit
        disciplineDrawdownPercent = nextDrawdown
        disciplineMaximumPositionPercent = nextMaximumPosition
        model.updatePortfolioDisciplineConfiguration(
            takeProfitPercent: nextTakeProfit,
            drawdownPercent: nextDrawdown,
            maximumPositionPercent: nextMaximumPosition
        )
    }

    private func portfolioDisciplineCard(_ status: PortfolioDisciplineStatus) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("持仓纪律状态")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("高水位随持仓成本变化自动重置 · \(clientAlertTime(status.updatedAt)) 更新")
                        .font(.system(size: 9.5))
                        .foregroundStyle(mutedText)
                }
                Spacer()
                Text(
                    "止盈 \(Int(disciplineTakeProfitPercent))% · 回撤 \(Int(disciplineDrawdownPercent))% · " +
                    "仓位 \(Int(disciplineMaximumPositionPercent))%"
                )
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(accentTint)
            }

            HStack(spacing: 10) {
                disciplineMetric(
                    "组合持有收益",
                    signedPercent(status.portfolioReturnPercent),
                    tint: status.portfolioReturnPercent >= 0 ? gainTint : lossTint
                )
                disciplineMetric(
                    "收益高水位",
                    signedPercent(status.portfolioPeakReturnPercent),
                    tint: accentTint
                )
                disciplineMetric(
                    "当前回撤",
                    signedPercent(status.portfolioDrawdownPercent),
                    tint: status.portfolioDrawdownPercent <= -disciplineDrawdownPercent
                        ? lossTint
                        : secondaryText
                )
                disciplineMetric(
                    "最高单只仓位",
                    status.highestPositionFund.map { disciplinePercent($0.positionPercent) } ?? "--",
                    tint: (status.highestPositionFund?.positionPercent ?? 0) >= disciplineMaximumPositionPercent
                        ? Color.orange
                        : secondaryText
                )
            }

            if !status.funds.isEmpty {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text("基金")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("持有收益").frame(width: 72, alignment: .center)
                        Text("高点回撤").frame(width: 72, alignment: .center)
                        Text("组合仓位").frame(width: 72, alignment: .center)
                        Text("状态").frame(width: 70, alignment: .center)
                    }
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(mutedText)
                    .padding(.horizontal, 11)
                    .frame(height: 30)

                    Divider().overlay(line)

                    ForEach(Array(status.funds.prefix(6))) { fund in
                        let state = disciplineFundState(fund)
                        HStack(spacing: 8) {
                            Text(disciplineShortFundName(fund.name))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(primaryText)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(signedPercent(fund.returnPercent))
                                .foregroundStyle(fund.returnPercent >= 0 ? gainTint : lossTint)
                                .frame(width: 72, alignment: .center)
                            Text(signedPercent(fund.drawdownPercent))
                                .foregroundStyle(fund.drawdownPercent <= -disciplineDrawdownPercent ? lossTint : secondaryText)
                                .frame(width: 72, alignment: .center)
                            Text(disciplinePercent(fund.positionPercent))
                                .foregroundStyle(fund.positionPercent >= disciplineMaximumPositionPercent ? Color.orange : secondaryText)
                                .frame(width: 72, alignment: .center)
                            Text(state.0)
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(state.1)
                                .frame(width: 70, alignment: .center)
                        }
                        .font(.system(size: 9.5, weight: .medium))
                        .monospacedDigit()
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background(raisedSurface.opacity(0.48))
                        if fund.id != status.funds.prefix(6).last?.id {
                            Divider().overlay(line).padding(.leading, 11)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(line, lineWidth: 1))
            }

            Text("回撤基于持有收益高水位；导入新的买卖记录导致成本变化超过 1% 时会自动重置对应高水位。规则只提醒复核，不会自动交易。")
                .font(.system(size: 9))
                .foregroundStyle(mutedText)
        }
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func disciplineMetric(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 8.5))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(raisedSurface.opacity(0.62), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func disciplineFundState(_ fund: PortfolioDisciplineFundStatus) -> (String, Color) {
        if fund.positionPercent >= disciplineMaximumPositionPercent {
            return ("仓位检查", Color.orange)
        }
        if fund.drawdownPercent <= -disciplineDrawdownPercent {
            return ("回撤检查", lossTint)
        }
        if fund.returnPercent >= disciplineTakeProfitPercent {
            return ("止盈检查", gainTint)
        }
        return ("正常", mutedText)
    }

    private func disciplinePercent(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }

    private func disciplineShortFundName(_ name: String) -> String {
        name
            .replacingOccurrences(of: "证券投资基金", with: "")
            .replacingOccurrences(of: "混合型", with: "")
            .replacingOccurrences(of: "指数型", with: "")
    }

    private func clientAlertSummaryMetric(
        title: String,
        value: String,
        subtitle: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
            Text(subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func clientAlertRow(_ alert: ClientAlert) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: clientAlertIcon(alert.kind))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(clientAlertTint(alert))
                .frame(width: 34, height: 34)
                .background(clientAlertTint(alert).opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(alert.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(primaryText)
                    if !alert.isRead {
                        Circle()
                            .fill(accentTint)
                            .frame(width: 6, height: 6)
                    }
                    if let feedback = alert.feedback {
                        Text(clientAlertFeedbackTitle(feedback))
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(clientAlertFeedbackTint(feedback))
                            .padding(.horizontal, 7)
                            .frame(height: 19)
                            .background(clientAlertFeedbackTint(feedback).opacity(0.10), in: Capsule())
                    }
                    Spacer()
                    Text(clientAlertTime(alert.createdAt))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(mutedText)
                }
                Text(alert.summary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    clientAlertFact("组合影响", alert.impact, tint: clientAlertTint(alert))
                    clientAlertFact("判断解除", alert.condition, tint: secondaryText)
                }

                if let outcome = alert.outcome {
                    clientAlertOutcomeView(outcome)
                } else {
                    HStack(spacing: 7) {
                        clientAlertFeedbackButton(
                            "有用",
                            icon: "hand.thumbsup",
                            selected: alert.feedback == .useful,
                            tint: lossTint
                        ) {
                            model.setClientAlertFeedback(alert.id, feedback: .useful)
                        }
                        clientAlertFeedbackButton(
                            "噪音",
                            icon: "speaker.slash",
                            selected: alert.feedback == .noise,
                            tint: mutedText
                        ) {
                            model.setClientAlertFeedback(alert.id, feedback: .noise)
                        }
                        if clientAlertSupportsWatching(alert.kind) {
                            clientAlertFeedbackButton(
                                alert.feedback == .watching ? "等待盘后" : "继续观察",
                                icon: "clock",
                                selected: alert.feedback == .watching,
                                tint: Color.orange
                            ) {
                                model.setClientAlertFeedback(alert.id, feedback: .watching)
                            }
                        }
                        Spacer()
                        if alert.feedback == nil {
                            Text("你的反馈会用于校准这类提醒")
                                .font(.system(size: 8.5))
                                .foregroundStyle(mutedText)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            alert.isRead ? surface : accentTint.opacity(isDayTheme ? 0.035 : 0.055),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(alert.isRead ? line : accentTint.opacity(0.18), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            model.markClientAlertRead(alert.id)
        }
    }

    private func clientAlertFeedbackButton(
        _ title: String,
        icon: String,
        selected: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(selected ? tint : secondaryText)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(
                    selected ? tint.opacity(0.10) : raisedSurface.opacity(0.65),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(selected ? tint.opacity(0.20) : line, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func clientAlertOutcomeView(_ outcome: ClientAlertOutcome) -> some View {
        HStack(spacing: 0) {
            clientAlertOutcomeMetric(
                "提醒后变化",
                outcome.changeAfterAlert.map(signedPercent) ?? signedMoney(outcome.portfolioImpact),
                tint: outcome.portfolioImpact >= 0 ? gainTint : lossTint
            )
            Divider().overlay(line).frame(height: 30).padding(.horizontal, 12)
            clientAlertOutcomeMetric(
                "最大不利波动",
                outcome.maximumAdverseMove.map { value in
                    outcome.changeAfterAlert == nil ? signedMoney(value) : signedPercent(value)
                } ?? "--",
                tint: lossTint
            )
            Divider().overlay(line).frame(height: 30).padding(.horizontal, 12)
            clientAlertOutcomeMetric(
                "收盘结果",
                outcome.recovered ? "已恢复" : "信号延续",
                tint: outcome.recovered ? lossTint : Color.orange
            )
            Divider().overlay(line).frame(height: 30).padding(.horizontal, 12)
            clientAlertOutcomeMetric(
                "组合最终影响",
                signedMoney(outcome.portfolioImpact),
                tint: outcome.portfolioImpact >= 0 ? gainTint : lossTint
            )
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(raisedSurface.opacity(0.68), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func clientAlertOutcomeMetric(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 8.5))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func clientAlertFeedbackTitle(_ feedback: ClientAlertFeedback) -> String {
        switch feedback {
        case .useful: "有用"
        case .noise: "噪音"
        case .watching: "观察中"
        }
    }

    private func clientAlertFeedbackTint(_ feedback: ClientAlertFeedback) -> Color {
        switch feedback {
        case .useful: lossTint
        case .noise: mutedText
        case .watching: Color.orange
        }
    }

    private func clientAlertFact(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(tint)
                .lineLimit(2)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(raisedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func clientAlertToast(_ alert: ClientAlert) -> some View {
        Button {
            model.markClientAlertRead(alert.id)
            model.dismissActiveClientAlert()
            withAnimation(.easeOut(duration: 0.15)) {
                section = .alerts
            }
        } label: {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: clientAlertIcon(alert.kind))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(clientAlertTint(alert))
                    .frame(width: 30, height: 30)
                    .background(clientAlertTint(alert).opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(alert.title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                        Spacer()
                        Text("查看")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(accentTint)
                    }
                    Text("\(alert.summary) \(alert.impact)")
                        .font(.system(size: 9.5))
                        .foregroundStyle(secondaryText)
                        .lineLimit(2)
                }
            }
            .padding(13)
            .frame(width: 352, alignment: .leading)
            .background(surface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(line, lineWidth: 1))
            .shadow(color: Color.black.opacity(isDayTheme ? 0.10 : 0.28), radius: 18, y: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func clientAlertIcon(_ kind: ClientAlertKind) -> String {
        switch kind {
        case .profitThreshold: "yensign.circle"
        case .rapidDrop: "arrow.down.right"
        case .driverMove: "scope"
        case .takeProfit: "flag.checkered"
        case .fundDrawdown: "chart.line.downtrend.xyaxis"
        case .portfolioDrawdown: "waveform.path.ecg"
        case .positionLimit: "chart.pie"
        }
    }

    private func clientAlertSupportsWatching(_ kind: ClientAlertKind) -> Bool {
        switch kind {
        case .takeProfit, .positionLimit:
            false
        case .profitThreshold, .rapidDrop, .driverMove, .fundDrawdown, .portfolioDrawdown:
            true
        }
    }

    private func clientAlertTint(_ alert: ClientAlert) -> Color {
        switch alert.kind {
        case .profitThreshold:
            alert.title.contains("跌破") ? lossTint : gainTint
        case .rapidDrop:
            lossTint
        case .driverMove:
            alert.severity == .important ? Color.orange : accentTint
        case .takeProfit:
            gainTint
        case .fundDrawdown, .portfolioDrawdown:
            lossTint
        case .positionLimit:
            Color.orange
        }
    }

    private func clientAlertTime(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return timeFormatter.string(from: date)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private func alertMoneyText(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return "¥\(formatter.string(from: NSNumber(value: value)) ?? "0")"
    }

    private var dailyRecords: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("每日组合简报")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(mutedText)
                    .padding(.horizontal, 5)

                if dailyRecordDates.isEmpty {
                    VStack(spacing: 9) {
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(accentTint.opacity(0.76))
                        Text("等待首份组合简报")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("刷新当日行情后自动生成")
                            .font(.system(size: 9.5))
                            .foregroundStyle(mutedText)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(dailyRecordDates.reversed(), id: \.self) { date in
                                let brief = model.dailyPortfolioBriefs.first { $0.date == date }
                                let review = model.dailyReviews.first { $0.date == date }
                                Button {
                                    selectedReviewDate = date
                                } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 5) {
                                                Text(recordDateTitle(date))
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                Text(brief?.status.title ?? "官方复盘")
                                                    .font(.system(size: 7.8, weight: .bold))
                                                    .foregroundStyle(
                                                        brief?.status == .official ? lossTint : accentTint
                                                    )
                                            }
                                            Text(
                                                brief?.headline
                                                    ?? "\(review?.upCount ?? 0) 涨 \(review?.downCount ?? 0) 跌"
                                            )
                                            .font(.system(size: 9.2))
                                            .foregroundStyle(mutedText)
                                            .lineLimit(1)
                                        }
                                        Spacer()
                                        let profit = brief?.todayProfit ?? review?.actualProfit ?? 0
                                        Text(signedMoney(profit))
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(profit >= 0 ? gainTint : lossTint)
                                            .monospacedDigit()
                                    }
                                    .foregroundStyle(primaryText)
                                    .padding(.horizontal, 12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(height: 54)
                                    .background(
                                        selectedReviewDate == date ? raisedSurface : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(width: 230)
            .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))

            if let brief = selectedDailyBrief {
                dailyBriefDetail(brief, review: selectedDailyReview)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let review = selectedDailyReview {
                dailyRecordDetail(review)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.seal")
                        .font(.system(size: 28, weight: .medium))
                        .foregroundStyle(accentTint.opacity(0.74))
                    Text("当日组合结论会自动留在这里")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(primaryText)
                    Text("盘中持续更新；全部官方净值公布后，自动转为官方收盘简报。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(mutedText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 330)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))
            }
        }
        .padding(22)
    }

    private func dailyBriefDetail(
        _ brief: DailyPortfolioBrief,
        review: DailyReview?
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(recordDateTitle(brief.date))
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(primaryText)
                            Text(brief.status.title)
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(brief.status == .official ? lossTint : accentTint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    (brief.status == .official ? lossTint : accentTint).opacity(0.10),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                        }
                        Text(brief.headline)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(secondaryText)
                        Text("生成于 \(recordTimeFormatter.string(from: brief.generatedAt))")
                            .font(.system(size: 9.5))
                            .foregroundStyle(mutedText)
                    }
                    Spacer()
                    Menu {
                        Button("复制文字摘要") {
                            copyDailyBrief(brief)
                        }
                        Divider()
                        Button("导出 Markdown…") {
                            exportDailyBrief(brief, format: .markdown)
                        }
                        Button("导出纯文本…") {
                            exportDailyBrief(brief, format: .plainText)
                        }
                    } label: {
                        Label("导出", systemImage: "square.and.arrow.up")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(secondaryText)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(
                                raisedSurface,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(signedMoney(brief.todayProfit))
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                            .foregroundStyle(brief.todayProfit >= 0 ? gainTint : lossTint)
                            .monospacedDigit()
                        Text("组合今日收益")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(mutedText)
                    }
                }
                .padding(18)
                .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))

                HStack(spacing: 10) {
                    briefMetric(
                        "组合涨跌",
                        signedPercent(brief.portfolioReturnPercent),
                        tint: brief.portfolioReturnPercent >= 0 ? gainTint : lossTint
                    )
                    briefMetric(
                        "定制基准超额",
                        brief.customExcessReturn.map(signedPercent) ?? "--",
                        tint: (brief.customExcessReturn ?? 0) >= 0 ? gainTint : lossTint
                    )
                    briefMetric(
                        "沪深300超额",
                        brief.broadExcessReturn.map(signedPercent) ?? "--",
                        tint: (brief.broadExcessReturn ?? 0) >= 0 ? gainTint : lossTint
                    )
                    briefMetric(
                        "基金分布",
                        "\(brief.upCount) 涨 \(brief.downCount) 跌 \(brief.flatCount) 平",
                        tint: primaryText
                    )
                }

                HStack(alignment: .top, spacing: 12) {
                    briefListCard(
                        title: "今日结论",
                        icon: "text.page",
                        items: brief.observations,
                        empty: "今日暂无足够数据形成观察结论",
                        tint: accentTint
                    )
                    briefListCard(
                        title: "需要留意",
                        icon: "exclamationmark.triangle",
                        items: brief.riskNotes,
                        empty: "当前未触发明确的组合风险提示",
                        tint: brief.riskNotes.isEmpty ? lossTint : Color.orange
                    )
                }

                if !brief.topContributors.isEmpty || !brief.bottomContributors.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionHeader("收益贡献拆解", subtitle: "持仓金额 × 当日基金涨跌")
                        HStack(alignment: .top, spacing: 12) {
                            briefContributionColumn(
                                title: "主要贡献",
                                contributions: brief.topContributors,
                                tint: gainTint
                            )
                            briefContributionColumn(
                                title: "主要拖累",
                                contributions: brief.bottomContributors,
                                tint: lossTint
                            )
                        }
                    }
                    .padding(16)
                    .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(line, lineWidth: 1))
                }

                if let review {
                    HStack(spacing: 10) {
                        briefMetric(
                            "官方最终收益",
                            signedMoney(review.actualProfit),
                            tint: review.actualProfit >= 0 ? gainTint : lossTint
                        )
                        briefMetric(
                            "盘中估算",
                            review.modeledProfit.map(signedMoney) ?? "--",
                            tint: (review.modeledProfit ?? 0) >= 0 ? gainTint : lossTint
                        )
                        briefMetric(
                            "平均估值误差",
                            review.meanAbsoluteError.map(percent) ?? "--",
                            tint: secondaryText
                        )
                        briefMetric(
                            "方向命中",
                            review.directionHitRate.map(percent) ?? "--",
                            tint: secondaryText
                        )
                    }
                }

                Text(brief.sourceNotes.joined(separator: " · "))
                    .font(.system(size: 8.8))
                    .foregroundStyle(mutedText)
                    .frame(maxWidth: .infinity, alignment: .center)
                Text("组合简报是对公开行情与导入持仓的结构化整理，不构成投资建议或自动交易指令。")
                    .font(.system(size: 8.8))
                    .foregroundStyle(mutedText)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    private func copyDailyBrief(_ brief: DailyPortfolioBrief) {
        let text = DailyPortfolioBriefExporter.render(brief, format: .plainText)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func exportDailyBrief(
        _ brief: DailyPortfolioBrief,
        format: DailyPortfolioBriefExportFormat
    ) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = DailyPortfolioBriefExporter.suggestedFileName(
            brief,
            format: format
        )
        panel.allowedContentTypes = format == .markdown
            ? [UTType(filenameExtension: "md") ?? .plainText]
            : [.plainText]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let text = DailyPortfolioBriefExporter.render(brief, format: format)
                try Data(text.utf8).write(to: url, options: .atomic)
            } catch {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "简报导出失败"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    private func briefMetric(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 8.8))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func briefListCard(
        title: String,
        icon: String,
        items: [String],
        empty: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(tint)
            if items.isEmpty {
                Text(empty)
                    .font(.system(size: 9.8))
                    .foregroundStyle(mutedText)
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 7) {
                        Circle()
                            .fill(tint)
                            .frame(width: 4, height: 4)
                            .padding(.top, 5)
                        Text(item)
                            .font(.system(size: 9.8, weight: .medium))
                            .foregroundStyle(secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func briefContributionColumn(
        title: String,
        contributions: [DailyBriefContribution],
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
            if contributions.isEmpty {
                Text("暂无")
                    .font(.system(size: 9.5))
                    .foregroundStyle(mutedText)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            } else {
                ForEach(contributions) { item in
                    HStack(spacing: 8) {
                        Text(shortName(item.name))
                            .font(.system(size: 9.8, weight: .medium))
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                        Spacer()
                        Text(signedPercent(item.returnPercent))
                            .font(.system(size: 9.2, weight: .medium))
                            .foregroundStyle(item.returnPercent >= 0 ? gainTint : lossTint)
                        Text(signedMoney(item.amount))
                            .font(.system(size: 9.8, weight: .semibold))
                            .foregroundStyle(item.amount >= 0 ? gainTint : lossTint)
                            .monospacedDigit()
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(raisedSurface.opacity(0.48), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func dailyRecordDetail(_ review: DailyReview) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(recordDateTitle(review.date))
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(primaryText)
                            Text("已确认")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(lossTint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(lossTint.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        Text("官方净值于 \(recordTimeFormatter.string(from: review.finalizedAt)) 完成复盘")
                            .font(.system(size: 10.5))
                            .foregroundStyle(mutedText)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(signedMoney(review.actualProfit))
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                            .foregroundStyle(review.actualProfit >= 0 ? gainTint : lossTint)
                            .monospacedDigit()
                        Text("最终组合收益")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(mutedText)
                    }
                }
                .padding(18)
                .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))

                HStack(spacing: 12) {
                    recordMetric(
                        "盘中估算",
                        review.modeledProfit.map(signedMoney) ?? "--",
                        review.modeledProfit == nil ? "当天缺少完整估值" : "收盘前最后有效快照",
                        tint: review.modeledProfit.map { $0 >= 0 ? gainTint : lossTint } ?? secondaryText
                    )
                    recordMetric(
                        "平均误差",
                        review.meanAbsoluteError.map(percent) ?? "--",
                        "基金涨跌幅绝对误差",
                        tint: primaryText
                    )
                    recordMetric(
                        "方向命中",
                        review.directionHitRate.map(percent) ?? "--",
                        "涨跌方向一致比例",
                        tint: primaryText
                    )
                    recordMetric(
                        "当日分布",
                        "\(review.upCount) 涨 \(review.downCount) 跌",
                        "\(review.funds.count) 只持仓基金",
                        tint: primaryText
                    )
                }

                HStack(alignment: .top, spacing: 12) {
                    recordInsightCard(
                        title: review.dominantFundProfit >= 0 ? "主要贡献" : "主要拖累",
                        name: shortName(review.dominantFundName),
                        value: signedMoney(review.dominantFundProfit),
                        detail: "以官方净值计算",
                        icon: review.dominantFundProfit >= 0 ? "arrow.up.right" : "arrow.down.right",
                        tint: review.dominantFundProfit >= 0 ? gainTint : lossTint
                    )
                    if let driverName = review.dominantDriverName,
                       let impact = review.dominantDriverImpact {
                        recordInsightCard(
                            title: "盘中最大股票驱动",
                            name: driverName,
                            value: signedMoney(impact),
                            detail: "\(review.dominantDriverChangePercent.map(signedPercent) ?? "--") · \(shortName(review.dominantDriverFundName ?? ""))",
                            icon: "scope",
                            tint: impact >= 0 ? gainTint : lossTint
                        )
                    } else {
                        recordInsightCard(
                            title: "盘中最大股票驱动",
                            name: "当天未保留明细",
                            value: "--",
                            detail: "后续交易日将自动记录",
                            icon: "scope",
                            tint: secondaryText
                        )
                    }
                }

                sectionHeader("逐基金结果", subtitle: "盘中估算与官方净值放在同一口径下比较")
                VStack(spacing: 0) {
                    ForEach(review.funds) { fund in
                        dailyFundReviewRow(fund)
                        if fund.id != review.funds.last?.id {
                            Divider().overlay(line)
                        }
                    }
                }
                .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(line, lineWidth: 1))
            }
        }
    }

    private func recordMetric(_ title: String, _ value: String, _ detail: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .monospacedDigit()
            Text(detail)
                .font(.system(size: 9.5))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func recordInsightCard(
        title: String,
        name: String,
        value: String,
        detail: String,
        icon: String,
        tint: Color
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(mutedText)
                Text(name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(mutedText)
                    .lineLimit(1)
            }
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func dailyFundReviewRow(_ fund: DailyFundReview) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(fund.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                Text("\(fund.code) · 持仓 \(money(fund.marketValue))")
                    .font(.system(size: 9.5))
                    .foregroundStyle(mutedText)
            }
            Spacer()
            valuePair("盘中估算", fund.modeledPercent.map(signedPercent) ?? "--", fund.modeledPercent ?? 0)
            valuePair("官方净值", signedPercent(fund.actualPercent), fund.actualPercent)
            valuePair("最终收益", signedMoney(fund.actualProfit), fund.actualProfit)
        }
        .padding(.horizontal, 16)
        .frame(height: 62)
    }

    private var validation: some View {
        let report = model.combinedAccuracyReport
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    validationMetricCard(
                        "平均绝对误差",
                        report.sampleCount > 0 ? percent(report.meanAbsoluteError) : "--",
                        "越低越接近官方净值"
                    )
                    validationMetricCard(
                        "方向命中率",
                        report.sampleCount > 0 ? percent(report.directionHitRate) : "--",
                        "上涨与下跌方向一致"
                    )
                    validationMetricCard(
                        "最大偏差",
                        report.sampleCount > 0 ? percent(report.maximumAbsoluteError) : "--",
                        "观察极端失真风险"
                    )
                    validationMetricCard(
                        "有效样本",
                        "\(report.sampleCount)",
                        "近20个配对样本"
                    )
                }

                VStack(alignment: .leading, spacing: 14) {
                    sectionHeader("自算与官方净值", subtitle: "每个点代表一个已完成验证的交易日")
                    validationChart(samples: report.samples)
                        .frame(height: 180)
                    HStack(spacing: 14) {
                        legendDot(gainTint, "盘中自算")
                        legendDot(accentTint, "官方净值")
                        Spacer()
                        Text(report.sampleCount > 0 ? "最近 \(report.sampleCount) 个样本" : "等待首个官方净值样本")
                            .font(.system(size: 10))
                            .foregroundStyle(mutedText)
                    }
                }
                .padding(18)
                .background(surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(line, lineWidth: 1))

                sectionHeader("分基金验证", subtitle: "识别哪只基金更适合参考盘中估值")
                VStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        validationFundRow(row)
                        if row.id != model.rows.last?.id {
                            Divider().overlay(line)
                        }
                    }
                }
                .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(line, lineWidth: 1))
            }
            .padding(22)
        }
    }

    private func validationChart(samples: [EstimateAccuracySample]) -> some View {
        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(raisedSurface.opacity(0.72))
                Path { path in
                    let rect = proxy.frame(in: .local).insetBy(dx: 12, dy: 10)
                    path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                    path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                }
                .stroke(line, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                if samples.count >= 2 {
                    accuracyPath(samples: samples, value: \.modeledPercent, size: proxy.size)
                        .stroke(gainTint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    accuracyPath(samples: samples, value: \.actualPercent, size: proxy.size)
                        .stroke(accentTint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                } else {
                    Text("等待更多盘后验证")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(mutedText)
                }
            }
        }
    }

    private func accuracyPath(
        samples: [EstimateAccuracySample],
        value: KeyPath<EstimateAccuracySample, Double>,
        size: CGSize
    ) -> Path {
        let values = samples.flatMap { [$0.modeledPercent, $0.actualPercent] }
        let bound = max(values.map(abs).max() ?? 1, 0.5)
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: 12, dy: 10)
        var path = Path()
        for (index, sample) in samples.enumerated() {
            let x = rect.minX + rect.width * CGFloat(index) / CGFloat(max(samples.count - 1, 1))
            let normalized = sample[keyPath: value] / bound
            let y = rect.midY - rect.height * 0.45 * CGFloat(normalized)
            if index == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }

    private func validationFundRow(_ row: FundRow) -> some View {
        let report = model.accuracyReports[row.holding.code] ?? EstimateAccuracyReport(samples: [])
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.holding.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(primaryText)
                Text(report.sampleCount > 0 ? "\(report.sampleCount) 个有效样本" : "正在积累样本")
                    .font(.system(size: 10))
                    .foregroundStyle(mutedText)
            }
            Spacer()
            validationValue("平均误差", report.sampleCount > 0 ? percent(report.meanAbsoluteError) : "--")
            validationValue("方向命中", report.sampleCount > 0 ? percent(report.directionHitRate) : "--")
            validationValue("最大偏差", report.sampleCount > 0 ? percent(report.maximumAbsoluteError) : "--")
        }
        .padding(.horizontal, 16)
        .frame(height: 62)
    }

    private func driverRow(_ driver: FundDriver) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(driver.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(primaryText)
                Text("\(driver.symbol) · 披露权重 \(percent(driver.weight))")
                    .font(.system(size: 10))
                    .foregroundStyle(mutedText)
            }
            Spacer()
            valuePair("股票涨跌", signedPercent(driver.changePercent), driver.changePercent)
            valuePair("预计贡献", signedPercent(driver.contributionPercent), driver.contributionPercent)
        }
        .padding(.horizontal, 16)
        .frame(height: 58)
    }

    private func explanationCard(_ row: FundRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("估值说明", systemImage: "info.circle")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(primaryText)
            Text(explanationText(row))
                .font(.system(size: 10.5))
                .foregroundStyle(secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func fundAccuracyCard(_ row: FundRow) -> some View {
        let report = model.accuracyReports[row.holding.code] ?? EstimateAccuracyReport(samples: [])
        return VStack(alignment: .leading, spacing: 10) {
            Label("估值可信度", systemImage: "checkmark.seal")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(primaryText)
            Text(report.sampleCount > 0 ? percent(report.meanAbsoluteError) : "校准中")
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(report.sampleCount > 0 ? accentTint : secondaryText)
            Text(report.sampleCount > 0
                 ? "近 \(report.sampleCount) 日平均误差"
                 : "官方净值公布后自动验证")
                .font(.system(size: 10))
                .foregroundStyle(mutedText)
            Spacer()
        }
        .padding(16)
        .frame(width: 220)
        .frame(minHeight: 112, alignment: .topLeading)
        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func detailMetric(_ title: String, _ value: String, _ rawValue: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(rawValue >= 0 ? gainTint : lossTint)
                .monospacedDigit()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func validationMetricCard(_ title: String, _ value: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(primaryText)
                .monospacedDigit()
            Text(subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(line, lineWidth: 1))
    }

    private func sectionHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(primaryText)
            Text(subtitle)
                .font(.system(size: 10))
                .foregroundStyle(mutedText)
        }
    }

    private func summaryInsightTile(
        label: String,
        title: String,
        value: String,
        detail: String,
        tint: Color,
        icon: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(mutedText)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(value)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(mutedText)
                .lineLimit(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity)
        .frame(height: 78, alignment: .topLeading)
        .background(raisedSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private var summaryAttentionCallout: some View {
        let attention = summaryAttention
        return HStack(spacing: 8) {
            Image(systemName: attention.icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(attention.tint)
            Text("\(attention.title)：\(attention.detail)")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(secondaryText)
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(
            attention.tint.opacity(isDayTheme ? 0.075 : 0.095),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(attention.tint.opacity(0.14), lineWidth: 0.5)
        )
    }

    private var compactSummaryHeadline: String {
        guard model.hasAnyEstimate else {
            return "等待今日行情"
        }
        let result: String
        if model.allFundsOfficial {
            result = model.todayProfit >= 0 ? "最终盈利" : "最终亏损"
        } else {
            result = model.todayProfit >= 0 ? "预计盈利" : "预计亏损"
        }
        return "\(result) \(money(model.todayProfit)) · \(summaryUpCount) 涨 \(summaryDownCount) 跌"
    }

    private var summaryTimestamp: String {
        guard let updated = model.lastUpdated else { return "等待更新" }
        return "截至 \(timeFormatter.string(from: updated))"
    }

    private var summaryUpCount: Int {
        model.rows.filter { $0.hasData && $0.estimatePercent > 0.005 }.count
    }

    private var summaryDownCount: Int {
        model.rows.filter { $0.hasData && $0.estimatePercent < -0.005 }.count
    }

    private var dominantFundRow: FundRow? {
        model.rows
            .filter(\.hasData)
            .max { abs($0.todayProfit) < abs($1.todayProfit) }
    }

    private var dominantFundMovementShare: Double {
        guard let dominantFundRow else { return 0 }
        let totalMovement = model.rows
            .filter(\.hasData)
            .reduce(0) { $0 + abs($1.todayProfit) }
        guard totalMovement > 0 else { return 0 }
        return abs(dominantFundRow.todayProfit) / totalMovement * 100
    }

    private var dominantDriverImpact: DriverImpact? {
        var impacts: [DriverImpact] = []
        for row in model.rows where row.hasData {
            for driver in row.estimate?.drivers ?? [] {
                impacts.append(
                    DriverImpact(
                        fundName: row.holding.name,
                        driver: driver,
                        amount: row.holding.marketValue * driver.contributionPercent / 100
                    )
                )
            }
        }
        return impacts.max { abs($0.amount) < abs($1.amount) }
    }

    private var summaryAttention: (icon: String, title: String, detail: String, tint: Color) {
        if !model.dataComplete {
            return (
                "exclamationmark.triangle",
                "数据未齐",
                "\(model.dataCompletenessText)，结果可能不完整",
                Color.orange
            )
        }
        if let risk = model.riskTips.first {
            return (
                "exclamationmark.triangle",
                "需要留意",
                risk,
                Color.orange
            )
        }
        if model.combinedAccuracyReport.sampleCount < 3, model.hasModeledEstimate {
            return (
                "clock.badge.checkmark",
                "估值仍在校准",
                "收盘后将用官方净值验证",
                accentTint
            )
        }
        return (
            "checkmark.circle",
            model.allFundsOfficial ? "官方净值已确认" : "数据状态正常",
            model.allFundsOfficial
                ? "今日小结已切换为最终结果"
                : "基金数据完整，未发现异常",
            lossTint
        )
    }

    private func validationMiniMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(primaryText)
                .monospacedDigit()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(raisedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func validationValue(_ title: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(primaryText)
                .monospacedDigit()
        }
        .frame(width: 90, alignment: .trailing)
    }

    private func valuePair(_ title: String, _ value: String, _ rawValue: Double) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(mutedText)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(rawValue >= 0 ? gainTint : lossTint)
                .monospacedDigit()
        }
        .frame(width: 82, alignment: .trailing)
    }

    private func sourceLabel(_ row: FundRow) -> some View {
        let title: String
        let tint: Color
        switch row.estimate?.dataSource {
        case .official:
            title = "官方净值"
            tint = .cyan
        case .modeled:
            title = "实时估算"
            tint = accentTint
        case .estimate:
            title = "第三方估值"
            tint = .orange
        case nil:
            title = "等待数据"
            tint = mutedText
        }
        return Text(title)
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func legendDot(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(mutedText)
    }

    private var selectedFundRow: FundRow? {
        guard let selectedFundCode else { return model.rows.first }
        return model.rows.first { $0.holding.code == selectedFundCode }
    }

    private var selectedDailyReview: DailyReview? {
        guard let selectedReviewDate else { return model.dailyReviews.last }
        return model.dailyReviews.first { $0.date == selectedReviewDate }
    }

    private var selectedDailyBrief: DailyPortfolioBrief? {
        guard let selectedReviewDate else { return model.dailyPortfolioBriefs.last }
        return model.dailyPortfolioBriefs.first { $0.date == selectedReviewDate }
    }

    private var dailyRecordDates: [String] {
        Set(model.dailyReviews.map(\.date) + model.dailyPortfolioBriefs.map(\.date)).sorted()
    }

    private func recordDateTitle(_ date: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "Asia/Shanghai")
        parser.dateFormat = "yyyy-MM-dd"
        guard let value = parser.date(from: date) else { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "M月d日 EEE"
        return formatter.string(from: value)
    }

    private var recordTimeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "HH:mm"
        return formatter
    }

    private var averageEstimatePercent: Double {
        let rows = model.rows.filter(\.hasData)
        let assets = rows.reduce(0) { $0 + $1.holding.marketValue }
        guard assets > 0 else { return 0 }
        return rows.reduce(0) { $0 + $1.estimatePercent * $1.holding.marketValue } / assets
    }

    private func portfolioExposure(_ row: FundRow) -> Double {
        guard model.importedAssets > 0 else { return 0 }
        return row.holding.marketValue / model.importedAssets * 100
    }

    private func explanationText(_ row: FundRow) -> String {
        guard let estimate = row.estimate else {
            return "暂时没有可用估值。客户端不会用旧数据替代今日结果。"
        }
        switch estimate.dataSource {
        case .official:
            return "当前显示基金公司公布的官方净值，盘中估算已完成当日验证。"
        case .modeled:
            let coverage = estimate.holdingsCoverage.map { "\(Int($0.rounded()))%" } ?? "--"
            let quotes = estimate.quotedHoldings.map(String.init) ?? "--"
            let disclosed = estimate.disclosedHoldings.map(String.init) ?? "--"
            return "根据最新披露持仓与股票行情自算，持仓覆盖 \(coverage)，有效行情 \(quotes)/\(disclosed)。披露持仓可能滞后，最终以官方净值为准。"
        case .estimate:
            return "当前使用第三方盘中估值，只作为方向参考；官方净值公布后将自动替换并记录误差。"
        }
    }

    private var sectionSubtitle: String {
        switch section {
        case .overview: "今天发生了什么，以及与你的持仓有什么关系"
        case .funds: "查看每只基金的表现、风险、专业基准和指数化替代研究候选"
        case .exposure: "看清跨基金重复持仓、行业集中和真正适合的比较基准"
        case .benchmark: "用组合定制基准看双重超额，并量化极端情景下的资产变化"
        case .recommendations: "每日筛选行情主线ETF，公开理由、风险与失效条件"
        case .recommendationReview: "追踪推荐后的收益、超额、回撤与失效结果"
        case .validation: "用官方净值持续检验盘中估值是否值得参考"
        case .alerts: "只在达到明确阈值时提醒，并说明与你的持仓有什么关系"
        case .records: "盘中整理组合结论，官方净值到齐后自动转为收盘简报"
        }
    }

    private func sectionShortcut(_ section: Section) -> KeyEquivalent {
        switch section {
        case .overview: "1"
        case .funds: "2"
        case .exposure: "3"
        case .benchmark: "4"
        case .recommendations: "5"
        case .recommendationReview: "6"
        case .validation: "7"
        case .alerts: "8"
        case .records: "9"
        }
    }

    private func shortName(_ name: String) -> String {
        name
            .replacingOccurrences(of: "混合型", with: "")
            .replacingOccurrences(of: "股票型", with: "")
            .replacingOccurrences(of: "发起式", with: "")
    }

    private func money(_ value: Double) -> String {
        "¥\(number(abs(value)))"
    }

    private func signedMoney(_ value: Double) -> String {
        "\(value >= 0 ? "+" : "-")¥\(number(abs(value)))"
    }

    private func percent(_ value: Double) -> String {
        "\(number(abs(value)))%"
    }

    private func signedPercent(_ value: Double) -> String {
        "\(value >= 0 ? "+" : "-")\(number(abs(value)))%"
    }

    private func number(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }

    private var timeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }
}

final class NetValueNotificationCoordinator: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let center = UNUserNotificationCenter.current()
    private let defaults = UserDefaults.standard

    func configure() {
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
            self?.refreshAuthorizationStatus()
        }
        refreshAuthorizationStatus()
    }

    private func refreshAuthorizationStatus() {
        center.getNotificationSettings { settings in
            let value: String
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                value = "已允许"
            case .denied:
                value = "已拒绝"
            case .notDetermined:
                value = "未选择"
            @unknown default:
                value = "未知"
            }
            Task { @MainActor in
                UserDefaults.standard.set(value, forKey: "notificationAuthorizationStatus")
            }
        }
    }

    func process(
        previous: [String: FundEstimate],
        current: [String: FundEstimate],
        freshCodes: Set<String>,
        holdings: [Holding],
        totalProfit: Double
    ) {
        guard !current.isEmpty else { return }
        let holdingsByCode = Dictionary(uniqueKeysWithValues: holdings.map { ($0.code, $0) })

        if !previous.isEmpty {
            for (code, estimate) in current where estimate.dataSource == .official {
                guard freshCodes.contains(code),
                      previous[code]?.dataSource != .official,
                      let holding = holdingsByCode[code] else { continue }
                let key = "notification.official.\(code).\(estimate.gztime)"
                guard !defaults.bool(forKey: key) else { continue }
                defaults.set(true, forKey: key)
                let profit = holding.marketValue * estimate.estimatePercent / 100
                send(
                    identifier: key,
                    title: "\(holding.name)净值已更新",
                    body: "官方\(estimate.estimatePercent >= 0 ? "上涨" : "下跌") \(signedPercent(estimate.estimatePercent))，今日\(profit >= 0 ? "赚" : "亏") \(signedMoney(profit))"
                )
            }
        }

        let holdingCodes = Set(holdings.map(\.code))
        let currentCodes = Set(current.keys)
        guard !holdingCodes.isEmpty,
              holdingCodes.isSubset(of: freshCodes),
              holdingCodes.isSubset(of: currentCodes),
              holdingCodes.allSatisfy({ current[$0]?.dataSource == .official }) else {
            return
        }

        let date = current.values.map(\.gztime).sorted().last ?? todayString()
        let allKey = "notification.allOfficial.\(date).\(holdingCodes.sorted().joined(separator: "-"))"
        guard !defaults.bool(forKey: allKey) else { return }
        defaults.set(true, forKey: allKey)
        send(
            identifier: allKey,
            title: "今日净值已全部更新",
            body: "今日最终\(totalProfit >= 0 ? "赚" : "亏") \(signedMoney(totalProfit))"
        )
    }

    func process(events: [FundImportantEvent]) {
        for event in events.prefix(3) {
            let key = "notification.fundEvent.\(event.id)"
            guard !defaults.bool(forKey: key) else { continue }
            defaults.set(true, forKey: key)
            send(
                identifier: key,
                title: "\(event.fundName) · \(event.kind.displayName)",
                body: event.title
            )
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    private func send(identifier: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }

    private func signedMoney(_ value: Double) -> String {
        "¥\(number(abs(value)))"
    }

    private func unsignedMoney(_ value: Double) -> String {
        "¥\(number(abs(value)))"
    }

    private func signedPercent(_ value: Double) -> String {
        "\(number(abs(value)))%"
    }

    private func number(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }

    private func todayString() -> String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}

struct EditableHoldingRow: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var code: String
    var marketValue: String
    var holdingProfit: String
    var shares: Double?
    var costAmount: Double?

    init(holding: Holding) {
        name = holding.name
        code = holding.code
        marketValue = HoldingsManagerView.formatAsset(holding.marketValue)
        holdingProfit = HoldingsManagerView.formatAsset(holding.holdingProfit)
        shares = holding.shares
        costAmount = holding.costAmount
    }

    init() {
        name = ""
        code = ""
        marketValue = ""
        holdingProfit = ""
        shares = nil
        costAmount = nil
    }

    var isEmpty: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            marketValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            holdingProfit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct HoldingsManagerView: View {
    @State private var rows: [EditableHoldingRow]
    @State private var accountAsset: String
    @State private var includesTodayProfit: Bool
    @State private var errorMessage: String?

    let onCancel: () -> Void
    let onSave: ([Holding], Double?, Bool) -> String?

    init(
        holdings: [Holding],
        accountAsset: Double,
        accountAssetIncludesTodayProfit: Bool,
        onCancel: @escaping () -> Void,
        onSave: @escaping ([Holding], Double?, Bool) -> String?
    ) {
        _rows = State(initialValue: holdings.map(EditableHoldingRow.init))
        _accountAsset = State(initialValue: HoldingsManagerView.formatAsset(accountAsset))
        _includesTodayProfit = State(initialValue: accountAssetIncludesTodayProfit)
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(alignment: .top, spacing: 16) {
                accountCard
                    .frame(width: 220)
                holdingsCard
            }
            .padding(18)
            Divider()
            footer
        }
        .frame(minWidth: 680, minHeight: 440)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 34, height: 34)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("管理持仓")
                    .font(.system(size: 17, weight: .semibold))
                Text("直接维护基金、持仓金额和基准持有收益；保存后会自动刷新估值。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("账户设置", systemImage: "wallet.pass")
                .font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 7) {
                Text("账户资产")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("例如 100000.00", text: $accountAsset)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))
            }
            Toggle("账户资产已包含今日估算收益", isOn: $includesTodayProfit)
                .font(.system(size: 12))
                .toggleStyle(.checkbox)
            Text("如果截图里的账户资产已经包含盘中估算收益，请勾选；否则总资产会自动加上今日估算。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            VStack(alignment: .leading, spacing: 4) {
                Text("\(activeRows.count) 只基金")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                Text("当前编辑列表")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var holdingsCard: some View {
        VStack(spacing: 0) {
            HStack {
                Label("持仓基金", systemImage: "list.bullet.rectangle")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    rows.append(EditableHoldingRow())
                } label: {
                    Label("添加基金", systemImage: "plus")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            HStack(spacing: 8) {
                Text("基金名称").frame(maxWidth: .infinity, alignment: .leading)
                Text("代码").frame(width: 76, alignment: .leading)
                Text("持仓金额").frame(width: 112, alignment: .trailing)
                Text("基准收益").frame(width: 112, alignment: .trailing)
                Text("").frame(width: 28)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach($rows) { $row in
                        holdingRow($row)
                        Divider()
                    }
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func holdingRow(_ row: Binding<EditableHoldingRow>) -> some View {
        HStack(spacing: 8) {
            TextField("基金名称", text: row.name)
                .textFieldStyle(.roundedBorder)
            TextField("代码", text: row.code)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 76)
            TextField("0.00", text: row.marketValue)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .frame(width: 112)
            TextField("0.00", text: row.holdingProfit)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .frame(width: 112)
            Button {
                rows.removeAll { $0.id == row.wrappedValue.id }
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("删除")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            } else {
                Text("基准收益是导入/录入时的持有收益，盘中会自动叠加今日收益。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("取消", action: onCancel)
            Button("保存") {
                save()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var activeRows: [EditableHoldingRow] {
        rows.filter { !$0.isEmpty }
    }

    private func save() {
        errorMessage = nil
        let parsedAsset = Self.parseAsset(accountAsset)
        guard parsedAsset != nil, (parsedAsset ?? 0) > 0 else {
            errorMessage = "账户资产格式不正确。"
            return
        }

        var holdings: [Holding] = []
        var seenCodes = Set<String>()
        for row in activeRows {
            let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let code = row.code.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !code.isEmpty else {
                errorMessage = "请补全基金名称和代码。"
                return
            }
            guard let marketValue = Self.parseAsset(row.marketValue), marketValue >= 0 else {
                errorMessage = "\(name) 的持仓金额格式不正确。"
                return
            }
            guard !seenCodes.contains(code) else {
                errorMessage = "基金代码 \(code) 重复。"
                return
            }
            seenCodes.insert(code)
            holdings.append(Holding(
                code: code,
                name: name,
                marketValue: marketValue,
                holdingProfit: Self.parseAsset(row.holdingProfit) ?? 0,
                shares: row.shares,
                costAmount: row.costAmount
            ))
        }

        guard !holdings.isEmpty else {
            errorMessage = "至少保留一只基金。"
            return
        }

        if let saveError = onSave(holdings, parsedAsset, includesTodayProfit) {
            errorMessage = saveError
        }
    }

    nonisolated static func parseAsset(_ text: String) -> Double? {
        Double(text
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines))
    }

    nonisolated static func formatAsset(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }
}

struct FundNotchPreferencesView: View {
    @AppStorage("showProfitSignal") private var showProfitSignal = true
    @AppStorage("profitSignalFlashEnabled") private var flashEnabled = true
    @AppStorage("profitSignalSize") private var signalSize = "medium"
    @AppStorage("notificationAuthorizationStatus") private var notificationStatus = "未选择"

    let onSignalVisibilityChanged: (Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "gearshape")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("偏好设置")
                        .font(.system(size: 17, weight: .semibold))
                    Text("调整红绿灯小组件的显示和动效。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(18)

            Divider()

            Form {
                Section("收益红绿灯") {
                    Toggle("显示收益红绿灯", isOn: $showProfitSignal)
                        .onChange(of: showProfitSignal) { _, newValue in
                            onSignalVisibilityChanged(newValue)
                        }

                    Picker("尺寸", selection: $signalSize) {
                        Text("小").tag("small")
                        Text("中").tag("medium")
                        Text("大").tag("large")
                    }
                    .pickerStyle(.segmented)

                    Toggle("收益变化时轻闪", isOn: $flashEnabled)
                }

                Section("系统通知") {
                    LabeledContent("通知权限", value: notificationStatus)
                    Link(
                        "打开系统通知设置",
                        destination: URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
                    )
                }
            }
            .formStyle(.grouped)
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .frame(width: 420, height: 360)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = PortfolioModel()
    private let importer = YangjibaoImporter()
    private let transactionImporter = AlipayTransactionImporter()
    private let notificationCoordinator = NetValueNotificationCoordinator()
    private var hoverController: NotchHoverController?
    private var profitSignalController: ProfitSignalController?
    private var statusItem: NSStatusItem?
    private var showMenuBarProfitItem: NSMenuItem?
    private var showProfitSignalItem: NSMenuItem?
    private var launchAtLoginItem: NSMenuItem?
    private var mainClientWindow: NSWindow?
    private var holdingsManagerWindow: NSWindow?
    private var preferencesWindow: NSWindow?
    private var refreshTimer: Timer?
    private let showMenuBarProfitPreferenceKey = "showMenuBarProfit"
    private let showProfitSignalPreferenceKey = "showProfitSignal"
    private let launchAtLoginPreferenceKey = "launchAtLoginEnabled"

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshFromShortcut),
            name: .fundNotchRefreshRequested,
            object: nil
        )
        configureStatusItem()
        configureMenuBarProfitPreference()
        notificationCoordinator.configure()
        model.onEstimatesUpdated = { [weak self] previous, current, freshCodes in
            guard let self else { return }
            self.notificationCoordinator.process(
                previous: previous,
                current: current,
                freshCodes: freshCodes,
                holdings: self.model.holdings,
                totalProfit: self.model.todayProfit
            )
            self.updateStatusItemTitle()
            self.scheduleNextSmartRefresh()
        }
        model.onNewFundImportantEvents = { [weak self] events in
            self?.notificationCoordinator.process(events: events)
        }
        model.load()
        hoverController = NotchHoverController(model: model) { [weak self] in
            self?.showMainClient()
        }
        if ProcessInfo.processInfo.environment["FUNDNOTCH_DESIGN_PREVIEW"] == "1" {
            hoverController?.showNow()
        } else {
            hoverController?.start()
            configureProfitSignal()
        }
        if ProcessInfo.processInfo.environment["FUNDNOTCH_CLIENT_PREVIEW"] == "1" {
            showMainClient()
        }
        configureLaunchAtLogin()
        scheduleNextSmartRefresh(after: 60)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: { $0.scheme == "fundnotch" }) else { return }
        switch url.host {
        case "brief":
            UserDefaults.standard.set(
                FundDesktopClientView.Section.records.rawValue,
                forKey: "clientSelectedSection"
            )
        case "refresh":
            Task {
                await model.refresh()
            }
        default:
            break
        }
        showMainClient()
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "基金"
        item.button?.toolTip = "FundNotch"

        let menu = NSMenu()
        let openClientItem = NSMenuItem(title: "打开今日基金客户端", action: #selector(showMainClient), keyEquivalent: "o")
        openClientItem.target = self
        menu.addItem(openClientItem)
        menu.addItem(.separator())

        let importItem = NSMenuItem(title: "导入完整持仓截图（养基宝）...", action: #selector(importScreenshot), keyEquivalent: "i")
        importItem.target = self
        menu.addItem(importItem)

        let importTransactionsItem = NSMenuItem(
            title: "导入支付宝交易截图...",
            action: #selector(importAlipayTransactions),
            keyEquivalent: "t"
        )
        importTransactionsItem.target = self
        menu.addItem(importTransactionsItem)

        let transactionLedgerItem = NSMenuItem(
            title: "查看交易台账...",
            action: #selector(showTransactionLedger),
            keyEquivalent: ""
        )
        transactionLedgerItem.target = self
        menu.addItem(transactionLedgerItem)

        let manageItem = NSMenuItem(title: "管理持仓...", action: #selector(manageHoldings), keyEquivalent: "e")
        manageItem.target = self
        menu.addItem(manageItem)

        let preferencesItem = NSMenuItem(title: "偏好设置...", action: #selector(openPreferences), keyEquivalent: ",")
        preferencesItem.target = self
        menu.addItem(preferencesItem)

        let refreshItem = NSMenuItem(title: "刷新估值", action: #selector(refreshNow), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)
        menu.addItem(.separator())

        let showProfitItem = NSMenuItem(title: "菜单栏显示今日收益", action: #selector(toggleMenuBarProfit), keyEquivalent: "")
        showProfitItem.target = self
        menu.addItem(showProfitItem)
        showMenuBarProfitItem = showProfitItem

        let showSignalItem = NSMenuItem(title: "显示收益信号灯", action: #selector(toggleProfitSignal), keyEquivalent: "")
        showSignalItem.target = self
        menu.addItem(showSignalItem)
        showProfitSignalItem = showSignalItem

        let launchItem = NSMenuItem(title: "登录时自动启动", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchItem.target = self
        menu.addItem(launchItem)
        launchAtLoginItem = launchItem
        updateLaunchAtLoginMenuState()
        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        item.menu = menu
        statusItem = item
    }

    @objc private func importScreenshot() {
        let panel = NSOpenPanel()
        panel.title = "选择养基宝截图"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .webP, .heic]

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        Task {
            do {
                let result = try await importer.importHoldings(from: url)
                guard let decision = showImportPreview(for: result) else { return }
                try model.replaceHoldings(
                    result.holdings,
                    accountAsset: decision.accountAsset,
                    accountAssetIncludesTodayProfit: decision.includesTodayProfit,
                    capturedAt: result.capturedAt
                )
                showAlert(title: "导入成功", message: "已导入 \(result.holdings.count) 只基金，并刷新估值。")
            } catch {
                showAlert(title: "导入失败", message: error.localizedDescription)
            }
        }
    }

    @objc private func importAlipayTransactions() {
        let panel = NSOpenPanel()
        panel.title = "选择支付宝基金买入或卖出详情截图"
        panel.message = "可一次选择多张；只会应用晚于最近完整持仓快照的交易。"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .webP, .heic]

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls
        Task {
            do {
                let imported = try await transactionImporter.importTransactions(
                    from: urls,
                    knownHoldings: model.holdings
                )
                let existing = try FundTransactionStore.load()
                let plan = FundTransactionPlanner.makePlan(
                    imported: imported,
                    existing: existing,
                    holdings: model.holdings,
                    baselineCapturedAt: model.snapshotCapturedAt
                )
                guard !plan.changes.isEmpty else {
                    let details = (
                        plan.issues +
                        (plan.duplicateCount > 0 ? ["\(plan.duplicateCount) 笔交易已导入过"] : [])
                    ).joined(separator: "\n")
                    showAlert(
                        title: "没有可应用的交易",
                        message: details.isEmpty ? "截图中没有新的可应用交易。" : details
                    )
                    return
                }
                guard showTransactionImportPreview(plan) else { return }

                let combined = (existing + plan.transactions)
                    .sorted { ($0.tradeDate ?? "") < ($1.tradeDate ?? "") }
                try FundTransactionStore.save(combined)
                do {
                    try model.replaceHoldings(
                        plan.nextHoldings,
                        accountAsset: plan.nextHoldings.reduce(0) { $0 + $1.marketValue },
                        accountAssetIncludesTodayProfit: false,
                        capturedAt: model.snapshotCapturedAt ?? Date()
                    )
                } catch {
                    try? FundTransactionStore.save(existing)
                    throw error
                }
                showAlert(
                    title: "交易导入成功",
                    message: "已记录并应用 \(plan.transactions.count) 笔交易，持仓估值将自动刷新。"
                )
            } catch {
                showAlert(title: "交易导入失败", message: error.localizedDescription)
            }
        }
    }

    @objc private func showTransactionLedger() {
        do {
            let transactions = try FundTransactionStore.load()
            let alert = NSAlert()
            alert.messageText = "支付宝基金交易台账"
            alert.informativeText = transactions.isEmpty
                ? "尚未导入交易截图。"
                : "共 \(transactions.count) 笔；以下显示最近 \(min(20, transactions.count)) 笔。"
            alert.alertStyle = .informational
            alert.addButton(withTitle: "好")

            if !transactions.isEmpty {
                let recent = Array(transactions.suffix(20).reversed())
                let text = recent.map { transaction in
                    let amount = transaction.confirmedAmount ??
                        ((transaction.confirmedShares ?? 0) * (transaction.confirmedNAV ?? 0))
                    return "\(transaction.tradeDate ?? "日期未知")  \(transaction.kind.title)  \(transaction.name)  ¥\(plainAsset(amount))"
                }.joined(separator: "\n")
                let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 560, height: 260))
                scrollView.hasVerticalScroller = true
                let textView = NSTextView(frame: scrollView.bounds)
                textView.string = text
                textView.isEditable = false
                textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
                textView.textContainerInset = NSSize(width: 8, height: 8)
                scrollView.documentView = textView
                alert.accessoryView = scrollView
            }
            alert.runModal()
        } catch {
            showAlert(title: "台账读取失败", message: error.localizedDescription)
        }
    }

    @objc private func refreshNow() {
        model.load()
    }

    @objc private func refreshFromShortcut() {
        showMainClient()
        Task {
            await model.refresh()
        }
    }

    @objc private func manageHoldings() {
        showHoldingsManager()
    }

    @objc private func openPreferences() {
        showPreferences()
    }

    @objc private func showMainClient() {
        if let mainClientWindow {
            mainClientWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = FundDesktopClientView(
            model: model,
            onManageHoldings: { [weak self] in
                self?.showHoldingsManager()
            }
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "今日基金"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.center()
        window.contentMinSize = NSSize(width: 920, height: 620)
        window.setFrameAutosaveName("FundDesktopClientWindow")
        window.contentView = NSHostingView(rootView: view)
        mainClientWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func scheduleNextSmartRefresh(after forcedInterval: TimeInterval? = nil) {
        refreshTimer?.invalidate()
        let interval = forcedInterval ?? smartRefreshInterval()
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshTimer = nil
                await self.model.refresh()
                if self.refreshTimer == nil {
                    self.scheduleNextSmartRefresh()
                }
            }
        }
        refreshTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func smartRefreshInterval(now: Date = Date()) -> TimeInterval {
        let tradingState = TradingCalendar.state(now: now)
        if tradingState.isClosed {
            return 30 * 60
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let weekday = calendar.component(.weekday, from: now)
        let hour = calendar.component(.hour, from: now)
        let minute = calendar.component(.minute, from: now)
        let minutesSinceMidnight = hour * 60 + minute

        guard (2...6).contains(weekday) else { return 30 * 60 }

        let morningTrading = (9 * 60 + 25)...(11 * 60 + 35)
        let afternoonTrading = (12 * 60 + 55)...(15 * 60 + 5)
        if morningTrading.contains(minutesSinceMidnight) || afternoonTrading.contains(minutesSinceMidnight) {
            return 60
        }

        let preMarket = (8 * 60 + 30)..<(9 * 60 + 25)
        let lunchBreak = (11 * 60 + 35)..<(12 * 60 + 55)
        if preMarket.contains(minutesSinceMidnight) || lunchBreak.contains(minutesSinceMidnight) {
            return 5 * 60
        }

        let waitingForNetValues = (15 * 60 + 5)..<(23 * 60)
        if waitingForNetValues.contains(minutesSinceMidnight) {
            return model.allFundsOfficial ? 30 * 60 : 5 * 60
        }

        return 30 * 60
    }

    @objc private func toggleMenuBarProfit() {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: showMenuBarProfitPreferenceKey), forKey: showMenuBarProfitPreferenceKey)
        updateMenuBarProfitMenuState()
        updateStatusItemTitle()
    }

    @objc private func toggleProfitSignal() {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: showProfitSignalPreferenceKey), forKey: showProfitSignalPreferenceKey)
        updateProfitSignalMenuState()
        profitSignalController?.setVisible(defaults.bool(forKey: showProfitSignalPreferenceKey))
    }

    private func configureMenuBarProfitPreference() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: showMenuBarProfitPreferenceKey) == nil {
            defaults.set(true, forKey: showMenuBarProfitPreferenceKey)
        }
        updateMenuBarProfitMenuState()
        updateStatusItemTitle()
    }

    private func updateMenuBarProfitMenuState() {
        showMenuBarProfitItem?.state = UserDefaults.standard.bool(forKey: showMenuBarProfitPreferenceKey) ? .on : .off
    }

    private func configureProfitSignal() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: showProfitSignalPreferenceKey) == nil {
            defaults.set(true, forKey: showProfitSignalPreferenceKey)
        }
        if defaults.object(forKey: "profitSignalFlashEnabled") == nil {
            defaults.set(true, forKey: "profitSignalFlashEnabled")
        }
        if defaults.object(forKey: "profitSignalSize") == nil {
            defaults.set("medium", forKey: "profitSignalSize")
        }
        let controller = ProfitSignalController(model: model)
        controller.onOpenPanel = { [weak self] in
            self?.hoverController?.showNow()
        }
        profitSignalController = controller
        updateProfitSignalMenuState()
        controller.setVisible(defaults.bool(forKey: showProfitSignalPreferenceKey))
    }

    private func updateProfitSignalMenuState() {
        showProfitSignalItem?.state = UserDefaults.standard.bool(forKey: showProfitSignalPreferenceKey) ? .on : .off
    }

    private func updateStatusItemTitle() {
        guard let button = statusItem?.button else { return }
        let showProfit = UserDefaults.standard.bool(forKey: showMenuBarProfitPreferenceKey)
        guard showProfit, model.hasAnyEstimate else {
            button.attributedTitle = NSAttributedString(string: "")
            button.image = nil
            button.title = "基金"
            button.toolTip = "今日基金"
            refreshStatusItemLayout(button)
            return
        }

        let profit = model.todayProfit
        let amountFormatter = NumberFormatter()
        amountFormatter.numberStyle = .decimal
        amountFormatter.maximumFractionDigits = 0
        let amount = amountFormatter.string(from: NSNumber(value: abs(profit))) ?? "0"

        button.attributedTitle = NSAttributedString(string: "")
        let isComplete = model.dataComplete
        button.image = statusDotImage(color: isComplete ? (profit >= 0 ? .systemRed : .systemGreen) : .systemGray)
        button.imagePosition = .imageLeading
        let displayedAmount = "¥\(amount)\(isComplete ? "" : "*")"
        button.title = displayedAmount
        button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let direction = profit >= 0 ? "赚" : "亏"
        button.toolTip = isComplete
            ? "今日\(direction) \(displayedAmount)"
            : "今日\(direction) \(displayedAmount)（\(model.dataCompletenessText)，*表示数据不完整）"
        refreshStatusItemLayout(button)
    }

    private func statusDotImage(color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 8, height: 8))
        image.lockFocus()
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: 1, y: 1, width: 6, height: 6)).fill()
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    private func refreshStatusItemLayout(_ button: NSStatusBarButton) {
        statusItem?.length = NSStatusItem.variableLength
        button.needsLayout = true
        button.needsDisplay = true
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
                UserDefaults.standard.set(false, forKey: launchAtLoginPreferenceKey)
            } else {
                try service.register()
                UserDefaults.standard.set(true, forKey: launchAtLoginPreferenceKey)
            }
            updateLaunchAtLoginMenuState()
            if service.status == .requiresApproval {
                showAlert(
                    title: "需要系统确认",
                    message: "请在“系统设置 → 通用 → 登录项与扩展”中允许“今日基金”。"
                )
            }
        } catch {
            updateLaunchAtLoginMenuState()
            showAlert(title: "设置失败", message: error.localizedDescription)
        }
    }

    private func configureLaunchAtLogin() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: launchAtLoginPreferenceKey) == nil {
            defaults.set(true, forKey: launchAtLoginPreferenceKey)
        }

        guard defaults.bool(forKey: launchAtLoginPreferenceKey) else {
            updateLaunchAtLoginMenuState()
            return
        }

        let service = SMAppService.mainApp
        if service.status == .notRegistered {
            do {
                try service.register()
            } catch {
                defaults.set(false, forKey: launchAtLoginPreferenceKey)
            }
        }
        updateLaunchAtLoginMenuState()
    }

    private func updateLaunchAtLoginMenuState() {
        switch SMAppService.mainApp.status {
        case .enabled:
            launchAtLoginItem?.state = .on
        case .requiresApproval:
            launchAtLoginItem?.state = .mixed
        default:
            launchAtLoginItem?.state = .off
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func showTransactionImportPreview(_ plan: TransactionImportPlan) -> Bool {
        let alert = NSAlert()
        alert.messageText = "确认应用支付宝交易"
        alert.informativeText = "请核对交易方向和持仓金额变化；确认后会写入本地台账并更新持仓。"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "应用 \(plan.changes.count) 笔交易")
        alert.addButton(withTitle: "取消")

        let width: CGFloat = 620
        let visibleChanges = Array(plan.changes.prefix(10))
        let issueLines = Array(plan.issues.prefix(3))
        let height = 86 + CGFloat(visibleChanges.count) * 28 +
            (issueLines.isEmpty && plan.duplicateCount == 0 ? 0 : 64)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))

        let warning = NSTextField(
            wrappingLabelWithString: "金额变更按截图中的确认金额，或“确认份额 × 确认净值”计算。建议定期再用完整持仓截图校准。"
        )
        warning.frame = NSRect(x: 0, y: height - 48, width: width, height: 40)
        warning.font = .systemFont(ofSize: 11)
        warning.textColor = .secondaryLabelColor
        container.addSubview(warning)

        let headerY = height - 72
        for (title, x, columnWidth, alignment) in [
            ("交易", CGFloat(0), CGFloat(56), NSTextAlignment.left),
            ("基金", CGFloat(64), CGFloat(270), NSTextAlignment.left),
            ("确认金额", CGFloat(342), CGFloat(92), NSTextAlignment.right),
            ("持仓变化", CGFloat(442), CGFloat(178), NSTextAlignment.right)
        ] {
            let label = NSTextField(labelWithString: title)
            label.frame = NSRect(x: x, y: headerY, width: columnWidth, height: 18)
            label.font = .systemFont(ofSize: 10, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.alignment = alignment
            container.addSubview(label)
        }

        for (index, change) in visibleChanges.enumerated() {
            let y = headerY - CGFloat(index + 1) * 28
            let kind = NSTextField(labelWithString: change.kind.title)
            kind.frame = NSRect(x: 0, y: y, width: 56, height: 20)
            kind.font = .systemFont(ofSize: 11, weight: .semibold)
            kind.textColor = change.kind == .buy ? .systemRed : .systemGreen
            container.addSubview(kind)

            let name = NSTextField(labelWithString: "\(change.name)  \(change.code)")
            name.frame = NSRect(x: 64, y: y, width: 270, height: 20)
            name.font = .systemFont(ofSize: 11)
            name.lineBreakMode = .byTruncatingTail
            container.addSubview(name)

            let amount = NSTextField(labelWithString: "¥\(plainAsset(change.amount))")
            amount.frame = NSRect(x: 342, y: y, width: 92, height: 20)
            amount.alignment = .right
            amount.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            container.addSubview(amount)

            let values = NSTextField(
                labelWithString: "¥\(plainAsset(change.beforeValue)) → ¥\(plainAsset(change.afterValue))"
            )
            values.frame = NSRect(x: 442, y: y, width: 178, height: 20)
            values.alignment = .right
            values.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            container.addSubview(values)
        }

        if !issueLines.isEmpty || plan.duplicateCount > 0 {
            var notes = issueLines
            if plan.duplicateCount > 0 {
                notes.append("\(plan.duplicateCount) 笔重复交易已自动跳过")
            }
            let note = NSTextField(wrappingLabelWithString: notes.joined(separator: "\n"))
            note.frame = NSRect(x: 0, y: 0, width: width, height: 54)
            note.font = .systemFont(ofSize: 10)
            note.textColor = .systemOrange
            container.addSubview(note)
        }

        alert.accessoryView = container
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func showImportPreview(for result: PortfolioImportResult) -> ImportPreviewDecision? {
        let alert = NSAlert()
        alert.messageText = "确认导入持仓"
        alert.informativeText = "请核对账户资产和基金列表，再决定是否覆盖当前数据。"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "导入")
        alert.addButton(withTitle: "取消")

        let width: CGFloat = 480
        let rowHeight: CGFloat = 22
        let visibleHoldings = Array(result.holdings.prefix(8))
        let height = 98 + CGFloat(visibleHoldings.count + 1) * rowHeight
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))

        let source = result.accountAssetWasDetected ? "截图识别" : "持仓金额合计"
        let assetLabel = NSTextField(labelWithString: "账户资产（\(source)）")
        assetLabel.frame = NSRect(x: 0, y: height - 28, width: 260, height: 22)
        assetLabel.font = .systemFont(ofSize: 12, weight: .medium)
        container.addSubview(assetLabel)

        let assetField = NSTextField(frame: NSRect(x: width - 150, y: height - 31, width: 150, height: 26))
        assetField.alignment = .right
        assetField.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        assetField.stringValue = plainAsset(result.accountAsset ?? 0)
        container.addSubview(assetField)

        let includesProfit = NSButton(checkboxWithTitle: "账户资产已包含今日估算收益", target: nil, action: nil)
        includesProfit.frame = NSRect(x: 0, y: height - 60, width: width, height: 22)
        includesProfit.state = .off
        includesProfit.font = .systemFont(ofSize: 11)
        container.addSubview(includesProfit)

        let headerY = height - 90
        let header = NSTextField(labelWithString: "基金")
        header.frame = NSRect(x: 0, y: headerY, width: 280, height: 18)
        header.textColor = .secondaryLabelColor
        header.font = .systemFont(ofSize: 10, weight: .medium)
        container.addSubview(header)

        let amountHeader = NSTextField(labelWithString: "持仓金额")
        amountHeader.frame = NSRect(x: width - 140, y: headerY, width: 140, height: 18)
        amountHeader.alignment = .right
        amountHeader.textColor = .secondaryLabelColor
        amountHeader.font = .systemFont(ofSize: 10, weight: .medium)
        container.addSubview(amountHeader)

        for (index, holding) in visibleHoldings.enumerated() {
            let y = headerY - CGFloat(index + 1) * rowHeight
            let name = NSTextField(labelWithString: "\(holding.name)  \(holding.code)")
            name.frame = NSRect(x: 0, y: y, width: 330, height: 18)
            name.lineBreakMode = .byTruncatingTail
            name.font = .systemFont(ofSize: 11)
            container.addSubview(name)

            let amount = NSTextField(labelWithString: "¥\(plainAsset(holding.marketValue))")
            amount.frame = NSRect(x: width - 140, y: y, width: 140, height: 18)
            amount.alignment = .right
            amount.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            container.addSubview(amount)
        }

        alert.accessoryView = container
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        guard let asset = parseAsset(assetField.stringValue), asset > 0 else {
            showAlert(title: "导入失败", message: "账户资产格式不正确。")
            return nil
        }

        return ImportPreviewDecision(
            accountAsset: asset,
            includesTodayProfit: includesProfit.state == .on
        )
    }

    private func showHoldingsManager() {
        let view = HoldingsManagerView(
            holdings: model.holdings,
            accountAsset: model.accountAsset ?? model.importedAssets,
            accountAssetIncludesTodayProfit: model.accountAssetIncludesTodayProfit,
            onCancel: { [weak self] in
                self?.holdingsManagerWindow?.close()
                self?.holdingsManagerWindow = nil
            },
            onSave: { [weak self] holdings, accountAsset, includesTodayProfit in
                guard let self else { return "内部状态异常，请重试。" }
                do {
                    try self.model.saveManualHoldings(
                        holdings,
                        accountAsset: accountAsset,
                        accountAssetIncludesTodayProfit: includesTodayProfit
                    )
                    self.holdingsManagerWindow?.close()
                    self.holdingsManagerWindow = nil
                    self.showAlert(title: "保存成功", message: "已更新 \(holdings.count) 只基金，并开始刷新估值。")
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "管理持仓"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentMinSize = NSSize(width: 680, height: 440)
        window.contentView = NSHostingView(rootView: view)
        holdingsManagerWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showPreferences() {
        if let preferencesWindow {
            preferencesWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = FundNotchPreferencesView { [weak self] visible in
            self?.profitSignalController?.setVisible(visible)
            self?.updateProfitSignalMenuState()
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "偏好设置"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: view)
        preferencesWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func plainAsset(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }

    private func parseAsset(_ text: String) -> Double? {
        Double(text
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = title.contains("失败") ? .warning : .informational
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}

struct ImportPreviewDecision {
    let accountAsset: Double
    let includesTodayProfit: Bool
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
