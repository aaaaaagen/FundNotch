import AppIntents
import Foundation
import WidgetKit

struct FundWidgetSnapshot: Codable, Sendable {
    let date: String
    let generatedAt: Date
    let status: String
    let totalAssets: Double
    let todayProfit: Double
    let portfolioReturnPercent: Double
    let customExcessReturn: Double?
    let broadExcessReturn: Double?
    let headline: String
    let observation: String?
    let riskNote: String?

    init(brief: DailyPortfolioBrief) {
        date = brief.date
        generatedAt = brief.generatedAt
        status = brief.status.title
        totalAssets = brief.totalAssets
        todayProfit = brief.todayProfit
        portfolioReturnPercent = brief.portfolioReturnPercent
        customExcessReturn = brief.customExcessReturn
        broadExcessReturn = brief.broadExcessReturn
        headline = brief.headline
        observation = brief.observations.first
        riskNote = brief.riskNotes.first
    }

    var shortcutSummary: String {
        let profit = String(format: "%@¥%.2f", todayProfit >= 0 ? "+" : "-", abs(todayProfit))
        let change = String(
            format: "%@%.2f%%",
            portfolioReturnPercent >= 0 ? "+" : "-",
            abs(portfolioReturnPercent)
        )
        var parts = ["\(date) \(status)", "\(headline)，今日收益 \(profit)，组合涨跌 \(change)"]
        if let observation { parts.append(observation) }
        if let riskNote { parts.append("留意：\(riskNote)") }
        return parts.joined(separator: "。")
    }
}

enum FundWidgetSnapshotStore {
    static func fileURL() throws -> URL {
        try FileManager.default
            .url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            .appendingPathComponent("FundNotch/widget-snapshot.json")
    }

    static func load() throws -> FundWidgetSnapshot? {
        let url = try fileURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try PersistenceStore.load(
            FundWidgetSnapshot.self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
    }

    static func save(_ snapshot: FundWidgetSnapshot) throws {
        try PersistenceStore.save(
            snapshot,
            to: fileURL(),
            dateEncodingStrategy: .iso8601
        )
        try PersistenceStore.save(
            snapshot,
            to: widgetExtensionFileURL(),
            dateEncodingStrategy: .iso8601
        )
        WidgetCenter.shared.reloadTimelines(ofKind: "FundNotchPortfolioWidget")
    }

    private static func widgetExtensionFileURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(
                "Library/Containers/local.codex.FundNotch.widget/Data/Library/Application Support/" +
                    "FundNotch/widget-snapshot.json"
            )
    }
}

struct ReadTodayFundBriefIntent: AppIntent {
    static let title: LocalizedStringResource = "查看今日基金简报"
    static let description = IntentDescription("读取今日基金最近一次生成的组合简报。")

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let summary: String
        if let snapshot = try FundWidgetSnapshotStore.load() {
            summary = snapshot.shortcutSummary
        } else {
            summary = "今日基金还没有生成组合简报，请先打开应用刷新数据。"
        }
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

struct OpenTodayFundIntent: AppIntent {
    static let title: LocalizedStringResource = "打开今日基金"
    static let description = IntentDescription("打开今日基金客户端。")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "已打开今日基金。")
    }
}

struct RefreshTodayFundIntent: AppIntent {
    static let title: LocalizedStringResource = "刷新今日基金"
    static let description = IntentDescription("打开今日基金并立即刷新行情、估值与组合简报。")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NotificationCenter.default.post(name: .fundNotchRefreshRequested, object: nil)
        return .result(dialog: "正在刷新今日基金。")
    }
}

struct FundNotchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ReadTodayFundBriefIntent(),
            phrases: [
                "查看\(.applicationName)简报",
                "用\(.applicationName)读今日组合"
            ],
            shortTitle: "查看组合简报",
            systemImageName: "doc.text.magnifyingglass"
        )
        AppShortcut(
            intent: RefreshTodayFundIntent(),
            phrases: [
                "刷新\(.applicationName)",
                "让\(.applicationName)更新基金"
            ],
            shortTitle: "刷新基金数据",
            systemImageName: "arrow.clockwise"
        )
        AppShortcut(
            intent: OpenTodayFundIntent(),
            phrases: ["打开\(.applicationName)"],
            shortTitle: "打开今日基金",
            systemImageName: "chart.line.uptrend.xyaxis"
        )
    }
}

extension Notification.Name {
    static let fundNotchRefreshRequested = Notification.Name("FundNotchRefreshRequested")
}
