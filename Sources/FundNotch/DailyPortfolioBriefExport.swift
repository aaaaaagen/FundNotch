import Foundation

enum DailyPortfolioBriefExportFormat: String, CaseIterable, Sendable {
    case markdown
    case plainText

    var fileExtension: String {
        switch self {
        case .markdown: "md"
        case .plainText: "txt"
        }
    }
}

enum DailyPortfolioBriefExporter {
    static func render(
        _ brief: DailyPortfolioBrief,
        format: DailyPortfolioBriefExportFormat
    ) -> String {
        switch format {
        case .markdown:
            markdown(brief)
        case .plainText:
            plainText(brief)
        }
    }

    static func suggestedFileName(
        _ brief: DailyPortfolioBrief,
        format: DailyPortfolioBriefExportFormat
    ) -> String {
        "今日基金组合简报-\(brief.date).\(format.fileExtension)"
    }

    private static func markdown(_ brief: DailyPortfolioBrief) -> String {
        var lines = [
            "# 今日基金组合简报",
            "",
            "- 日期：\(brief.date)",
            "- 状态：\(brief.status.title)",
            "- 生成时间：\(timestamp(brief.generatedAt))",
            "",
            "## 今日概览",
            "",
            "\(brief.headline)",
            "",
            "| 指标 | 数值 |",
            "| --- | ---: |",
            "| 组合资产 | \(money(brief.totalAssets)) |",
            "| 今日收益 | \(signedMoney(brief.todayProfit)) |",
            "| 组合涨跌 | \(signedPercent(brief.portfolioReturnPercent)) |",
            "| 定制基准超额 | \(brief.customExcessReturn.map(signedPercent) ?? "--") |",
            "| 沪深300超额 | \(brief.broadExcessReturn.map(signedPercent) ?? "--") |",
            "| 基金分布 | \(brief.upCount) 涨 / \(brief.downCount) 跌 / \(brief.flatCount) 平 |"
        ]
        appendSection("今日结论", items: brief.observations, to: &lines)
        appendSection("需要留意", items: brief.riskNotes, to: &lines)

        if !brief.topContributors.isEmpty || !brief.bottomContributors.isEmpty {
            lines += ["", "## 收益贡献", "", "| 基金 | 涨跌 | 贡献 |", "| --- | ---: | ---: |"]
            for item in brief.topContributors + brief.bottomContributors {
                lines.append(
                    "| \(escaped(item.name)) | \(signedPercent(item.returnPercent)) | \(signedMoney(item.amount)) |"
                )
            }
        }
        lines += [
            "",
            "## 数据口径",
            ""
        ]
        lines += brief.sourceNotes.map { "- \($0)" }
        lines += [
            "",
            "> 组合简报是对公开行情与导入持仓的结构化整理，不构成投资建议或自动交易指令。",
            ""
        ]
        return lines.joined(separator: "\n")
    }

    private static func plainText(_ brief: DailyPortfolioBrief) -> String {
        var lines = [
            "今日基金组合简报 · \(brief.date) · \(brief.status.title)",
            brief.headline,
            "组合资产 \(money(brief.totalAssets))",
            "今日收益 \(signedMoney(brief.todayProfit))",
            "组合涨跌 \(signedPercent(brief.portfolioReturnPercent))",
            "定制基准超额 \(brief.customExcessReturn.map(signedPercent) ?? "--")",
            "沪深300超额 \(brief.broadExcessReturn.map(signedPercent) ?? "--")",
            "\(brief.upCount) 涨 \(brief.downCount) 跌 \(brief.flatCount) 平"
        ]
        if !brief.observations.isEmpty {
            lines.append("今日结论：" + brief.observations.joined(separator: "；"))
        }
        if !brief.riskNotes.isEmpty {
            lines.append("需要留意：" + brief.riskNotes.joined(separator: "；"))
        }
        lines.append("仅作信息辅助，不构成投资建议。")
        return lines.joined(separator: "\n")
    }

    private static func appendSection(_ title: String, items: [String], to lines: inout [String]) {
        guard !items.isEmpty else { return }
        lines += ["", "## \(title)", ""]
        lines += items.map { "- \($0)" }
    }

    private static func timestamp(_ value: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: value)
    }

    private static func money(_ value: Double) -> String {
        String(format: "¥%.2f", value)
    }

    private static func signedMoney(_ value: Double) -> String {
        String(format: "%@¥%.2f", value >= 0 ? "+" : "-", abs(value))
    }

    private static func signedPercent(_ value: Double) -> String {
        String(format: "%@%.2f%%", value >= 0 ? "+" : "-", abs(value))
    }

    private static func escaped(_ value: String) -> String {
        value.replacingOccurrences(of: "|", with: "\\|")
    }
}
