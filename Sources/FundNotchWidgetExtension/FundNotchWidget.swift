import SwiftUI
import WidgetKit

private struct WidgetFundSnapshot: Codable {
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
}

private struct FundWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetFundSnapshot?
}

private struct FundWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> FundWidgetEntry {
        FundWidgetEntry(date: Date(), snapshot: previewSnapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping (FundWidgetEntry) -> Void) {
        completion(FundWidgetEntry(date: Date(), snapshot: loadSnapshot() ?? previewSnapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FundWidgetEntry>) -> Void) {
        let entry = FundWidgetEntry(date: Date(), snapshot: loadSnapshot())
        let refresh = Date().addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }

    private func loadSnapshot() -> WidgetFundSnapshot? {
        do {
            let url = try FileManager.default
                .url(
                    for: .applicationSupportDirectory,
                    in: .userDomainMask,
                    appropriateFor: nil,
                    create: false
                )
                .appendingPathComponent("FundNotch/widget-snapshot.json")
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(WidgetFundSnapshot.self, from: data)
        } catch {
            return nil
        }
    }

    private var previewSnapshot: WidgetFundSnapshot {
        WidgetFundSnapshot(
            date: "2026-07-29",
            generatedAt: Date(),
            status: "盘中估算",
            totalAssets: 100_000,
            todayProfit: 328.56,
            portfolioReturnPercent: 0.36,
            customExcessReturn: 0.18,
            broadExcessReturn: 0.24,
            headline: "组合今日上涨 0.36%",
            observation: "主要贡献来自成长科技持仓",
            riskNote: nil
        )
    }
}

private struct FundNotchWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FundWidgetEntry

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                content(snapshot)
            } else {
                emptyState
            }
        }
        .containerBackground(for: .widget) {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.09, blue: 0.11),
                    Color(red: 0.045, green: 0.05, blue: 0.065)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .widgetURL(URL(string: "fundnotch://brief"))
    }

    private func content(_ snapshot: WidgetFundSnapshot) -> some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 7 : 9) {
            HStack {
                Label("今日基金", systemImage: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.86))
                Spacer()
                Text(snapshot.status)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.52))
            }

            Text(signedMoney(snapshot.todayProfit))
                .font(.system(size: family == .systemSmall ? 24 : 28, weight: .semibold, design: .rounded))
                .foregroundStyle(profitColor(snapshot.todayProfit))
                .minimumScaleFactor(0.72)
                .lineLimit(1)
            HStack(spacing: 10) {
                metric("组合涨跌", signedPercent(snapshot.portfolioReturnPercent))
                if family != .systemSmall {
                    metric("定制超额", snapshot.customExcessReturn.map(signedPercent) ?? "--")
                    metric("沪深300超额", snapshot.broadExcessReturn.map(signedPercent) ?? "--")
                }
            }
            Spacer(minLength: 0)
            Text(family == .systemSmall ? snapshot.headline : (snapshot.observation ?? snapshot.headline))
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.70))
                .lineLimit(family == .systemSmall ? 2 : 1)
            Text(relativeTime(snapshot.generatedAt))
                .font(.system(size: 8))
                .foregroundStyle(.white.opacity(0.38))
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("今日基金", systemImage: "chart.line.uptrend.xyaxis")
                .font(.system(size: 11, weight: .semibold))
            Spacer()
            Text("等待组合简报")
                .font(.system(size: 15, weight: .semibold))
            Text("打开今日基金并刷新一次")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.white.opacity(0.86))
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 7.5))
                .foregroundStyle(.white.opacity(0.38))
            Text(value)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.82))
                .monospacedDigit()
        }
    }

    private func signedMoney(_ value: Double) -> String {
        String(format: "%@¥%.2f", value >= 0 ? "+" : "-", abs(value))
    }

    private func signedPercent(_ value: Double) -> String {
        String(format: "%@%.2f%%", value >= 0 ? "+" : "-", abs(value))
    }

    private func profitColor(_ value: Double) -> Color {
        value >= 0
            ? Color(red: 1.00, green: 0.40, blue: 0.38)
            : Color(red: 0.31, green: 0.83, blue: 0.56)
    }

    private func relativeTime(_ value: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: value, relativeTo: Date())
    }
}

struct FundNotchPortfolioWidget: Widget {
    let kind = "FundNotchPortfolioWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: FundWidgetProvider()) { entry in
            FundNotchWidgetView(entry: entry)
        }
        .configurationDisplayName("今日基金组合")
        .description("查看最近一次组合收益、涨跌和双重超额。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct FundNotchWidgetBundle: WidgetBundle {
    var body: some Widget {
        FundNotchPortfolioWidget()
    }
}
