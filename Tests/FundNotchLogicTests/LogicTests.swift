import Foundation

struct RecognizedLine: Sendable {
    let text: String
    let x: Double
    let y: Double
}

struct FundSearchMatch: Sendable {
    let code: String
    let name: String
}

final class FundSearchService: @unchecked Sendable {
    func searchBestMatch(for query: String) async throws -> FundSearchMatch? { nil }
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

private struct LogicTestFailure: Error, CustomStringConvertible {
    let description: String
}

private func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: String,
    file: StaticString = #fileID,
    line: UInt = #line
) throws {
    guard condition() else {
        throw LogicTestFailure(description: "\(file):\(line): \(message)")
    }
}

@main
struct FundNotchLogicTests {
    static func main() throws {
        try testTradingCalendar()
        try testRecommendationRules()
        try testAlertPolicy()
        try testPortfolioMath()
        try testImportValueParser()
        try testEstimateCalibration()
        try testPersistence()
        try testHoldingMigration()
        try testAlipayTransactionParser()
        try testTransactionPlanner()
        try testPortfolioIntelligence()
        try testPortfolioBenchmarkAnalytics()
        try testMarketFundFlowParser()
        try testPortfolioDiscipline()
        try testFundComparison()
        try testDailyPortfolioBrief()
        try testFundImportantEvents()
        print("FundNotch logic tests passed: 87 assertions")
    }

    private static func testTradingCalendar() throws {
        try expect(TradingCalendar.state(now: date("2026-07-28 10:00")) == .trading, "上午应为交易中")
        try expect(TradingCalendar.state(now: date("2026-07-28 12:00")) == .breakTime, "午间应休市")
        try expect(
            TradingCalendar.state(now: date("2026-10-01 10:00")) == .closed("节假日"),
            "法定节假日应休市"
        )
        try expect(
            TradingCalendar.state(now: date("2027-01-04 10:00")) == .closed("交易日历待更新"),
            "未维护年份应安全停止盘中估值"
        )
    }

    private static func testRecommendationRules() throws {
        let invalidated = Array(repeating: 10.0, count: 20) + [9.0, 8.0]
        try expect(
            RecommendationRules.priceRuleInvalidated(indices: [20, 21], closes: invalidated),
            "连续两日低于 MA20 应失效"
        )
        let recovered = Array(repeating: 10.0, count: 20) + [9.0, 11.0]
        try expect(
            !RecommendationRules.priceRuleInvalidated(indices: [20, 21], closes: recovered),
            "仅一日低于 MA20 不应失效"
        )
        let drawdown = RecommendationRules.maximumDrawdown(
            basePrice: 10,
            indices: [0, 1, 2],
            closes: [11, 8.8, 9.5]
        )
        try expect(abs(drawdown - -20) < 0.0001, "最大回撤应以信号价为初始峰值")
        try expect(
            RecommendationRules.subsequentSessionIndices(
                signalDate: "20260724",
                dates: ["20260724", "20260727", "20260728", "20260729"]
            ) == [1, 2, 3],
            "horizon 只能计算后续交易日"
        )
    }

    private static func testAlertPolicy() throws {
        let noisy = (0..<3).map { _ in alert(feedback: .noise) }
        try expect(
            ClientAlertPolicy.calibrated(from: noisy).rapidDropThreshold < -1,
            "噪音反馈应降低提醒敏感度"
        )
        let useful = (0..<3).map { _ in alert(feedback: .useful) }
        try expect(
            ClientAlertPolicy.calibrated(from: useful).rapidDropThreshold > -1,
            "有用反馈应提高提醒敏感度"
        )
        try expect(
            ClientAlertPolicy.canSettle(
                alert: alert(feedback: .watching),
                officialDates: ["2026-07-29"]
            ),
            "跨日取得官方净值后应允许补算观察结果"
        )
    }

    private static func testPortfolioDiscipline() throws {
        let configuration = PortfolioDisciplineConfiguration(
            takeProfitPercent: 20,
            drawdownPercent: 5,
            maximumPositionPercent: 50
        )
        let initial = PortfolioDisciplineEvaluator.evaluate(
            holdings: [
                disciplineHolding(code: "A", cost: 100, returnPercent: 25),
                disciplineHolding(code: "B", cost: 100, returnPercent: 0)
            ],
            previousState: nil,
            configuration: configuration,
            now: date("2026-07-28 14:00")
        )
        try expect(initial.signals.contains { $0.kind == .takeProfit }, "首次达到止盈线应提醒")
        try expect(initial.signals.contains { $0.kind == .positionLimit }, "首次超过仓位上限应提醒")
        try expect(!initial.signals.contains { $0.kind == .fundDrawdown }, "建立高水位时不应误报回撤")

        let unchanged = PortfolioDisciplineEvaluator.evaluate(
            holdings: [
                disciplineHolding(code: "A", cost: 100, returnPercent: 25),
                disciplineHolding(code: "B", cost: 100, returnPercent: 0)
            ],
            previousState: initial.state,
            configuration: configuration,
            now: date("2026-07-28 14:05")
        )
        try expect(unchanged.signals.isEmpty, "条件持续期间不应重复提醒")

        let dropped = PortfolioDisciplineEvaluator.evaluate(
            holdings: [
                disciplineHolding(code: "A", cost: 100, returnPercent: 10),
                disciplineHolding(code: "B", cost: 100, returnPercent: 0)
            ],
            previousState: unchanged.state,
            configuration: configuration,
            now: date("2026-07-29 14:00")
        )
        try expect(dropped.signals.contains { $0.kind == .fundDrawdown }, "基金从高水位回撤应提醒")
        try expect(dropped.signals.contains { $0.kind == .portfolioDrawdown }, "组合从高水位回撤应提醒")
        try expect(
            (dropped.status.funds.first { $0.code == "A" }?.drawdownPercent ?? 0) < -10,
            "基金回撤应按收益因子相对高点计算"
        )

        let reset = PortfolioDisciplineEvaluator.evaluate(
            holdings: [
                disciplineHolding(code: "A", cost: 150, returnPercent: 5),
                disciplineHolding(code: "B", cost: 100, returnPercent: 0)
            ],
            previousState: dropped.state,
            configuration: configuration,
            now: date("2026-07-30 14:00")
        )
        try expect(
            abs(reset.status.funds.first { $0.code == "A" }?.drawdownPercent ?? 1) < 0.0001,
            "成本变化超过 1% 时应重置基金高水位"
        )
    }

    private static func testFundComparison() throws {
        let metrics = try unwrap(
            FundPerformanceCalculator.metrics(
                points: [
                    FundNAVPoint(date: "2025-07-01", value: 100),
                    FundNAVPoint(date: "2025-10-01", value: 120),
                    FundNAVPoint(date: "2026-01-01", value: 110),
                    FundNAVPoint(date: "2026-04-01", value: 130),
                    FundNAVPoint(date: "2026-06-01", value: 125),
                    FundNAVPoint(date: "2026-07-01", value: 150)
                ]
            ),
            "应生成基金历史表现指标"
        )
        try expect(abs((metrics.oneYearReturn ?? 0) - 50) < 0.0001, "近一年收益计算应正确")
        try expect(
            abs((metrics.threeMonthReturn ?? 0) - (150.0 / 130.0 - 1) * 100) < 0.0001,
            "近三月收益应使用最接近目标日期的净值"
        )
        try expect(
            abs((metrics.maximumDrawdown ?? 0) - (110.0 / 120.0 - 1) * 100) < 0.0001,
            "最大回撤应从历史高点计算"
        )
        try expect(metrics.sampleCount == 6, "历史净值样本数应保留")

        let lowCarbon = FundComparisonHoldingInput(
            code: "A",
            name: "低碳经济混合",
            marketValue: 100,
            holdingReturnPercent: 0,
            todayReturnPercent: 0,
            fundType: "混合型",
            benchmarkName: "中证内地低碳经济主题指数",
            officialBenchmark: "中证内地低碳经济主题指数收益率*70%+中证全债指数收益率*30%"
        )
        let alternatives = FundAlternativeMatcher.candidates(for: lowCarbon)
        try expect(alternatives.first?.item.code == "516160", "低碳主题应优先匹配新能源ETF")
        try expect(
            alternatives.first?.coverage.contains("部分") == true,
            "复合合同基准应明确候选只覆盖部分风格"
        )
        let unmatched = FundAlternativeMatcher.candidates(
            for: FundComparisonHoldingInput(
                code: "B",
                name: "无法分类基金",
                marketValue: 100,
                holdingReturnPercent: 0,
                todayReturnPercent: nil,
                fundType: "其他",
                benchmarkName: "未知基准",
                officialBenchmark: ""
            )
        )
        try expect(unmatched.isEmpty, "没有明确语义匹配时不应强行给出替代候选")
    }

    private static func testDailyPortfolioBrief() throws {
        let brief = DailyPortfolioBriefBuilder.make(
            input: DailyPortfolioBriefInput(
                date: "2026-07-29",
                generatedAt: date("2026-07-29 14:00"),
                status: .intradayEstimate,
                totalAssets: 110_000,
                funds: [
                    DailyBriefFundInput(
                        code: "A",
                        name: "甲基金",
                        marketValue: 60_000,
                        todayReturnPercent: 2,
                        isCurrentDay: true
                    ),
                    DailyBriefFundInput(
                        code: "B",
                        name: "乙基金",
                        marketValue: 40_000,
                        todayReturnPercent: -1,
                        isCurrentDay: true
                    ),
                    DailyBriefFundInput(
                        code: "C",
                        name: "丙基金",
                        marketValue: 10_000,
                        todayReturnPercent: nil,
                        isCurrentDay: false
                    )
                ],
                customBenchmarkReturn: 0.5,
                broadBenchmarkReturn: -0.2,
                customExcessReturn: 0.23,
                broadExcessReturn: 0.93,
                benchmarkCoveragePercent: 75,
                shanghaiIndexReturn: -0.5,
                marketNetInflow: -80_000_000_000,
                portfolioDrawdownPercent: -6,
                highestPositionPercent: 60,
                highestPositionName: "甲基金",
                maximumOverlapPercent: nil,
                maximumOverlapNames: nil,
                worstStressName: "A股调整",
                worstStressLoss: -12_000,
                dataWarnings: []
            )
        )
        try expect(abs(brief.todayProfit - 800) < 0.0001, "组合简报应正确汇总基金贡献")
        try expect(
            abs(brief.portfolioReturnPercent - 800.0 / 110_000 * 100) < 0.0001,
            "组合简报收益率应使用全部持仓金额作为分母"
        )
        try expect(brief.topContributors.first?.code == "A", "应识别主要正贡献基金")
        try expect(brief.bottomContributors.first?.code == "B", "应识别主要拖累基金")
        try expect(
            brief.riskNotes.contains { $0.contains("2/3") }
                && brief.riskNotes.contains { $0.contains("仓位") },
            "简报应披露数据缺口和集中仓位"
        )
        let markdown = DailyPortfolioBriefExporter.render(brief, format: .markdown)
        try expect(markdown.contains("# 今日基金组合简报"), "Markdown 导出应包含文档标题")
        try expect(markdown.contains("| 今日收益 | +¥800.00 |"), "Markdown 导出应包含精确收益")
        try expect(markdown.contains("不构成投资建议"), "导出简报应保留使用边界")
        try expect(
            DailyPortfolioBriefExporter.suggestedFileName(brief, format: .plainText)
                == "今日基金组合简报-2026-07-29.txt",
            "导出文件名应包含日期和正确扩展名"
        )
    }

    private static func testPortfolioMath() throws {
        try expect(
            PortfolioMath.totalAssets(
                accountAsset: 100_000,
                importedAssets: 90_000,
                todayProfit: 500,
                snapshotIncludesTodayProfit: false
            ) == 100_500,
            "未包含今日收益时应加总"
        )
        try expect(
            PortfolioMath.totalAssets(
                accountAsset: 100_500,
                importedAssets: 90_000,
                todayProfit: 500,
                snapshotIncludesTodayProfit: true
            ) == 100_500,
            "已包含今日收益时不得重复计算"
        )
    }

    private static func testPortfolioIntelligence() throws {
        let holdings = [
            Holding(code: "A", name: "甲基金", marketValue: 60_000, holdingProfit: 0),
            Holding(code: "B", name: "乙基金", marketValue: 40_000, holdingProfit: 0)
        ]
        let disclosures = [
            FundDisclosure(
                fundCode: "A",
                disclosureDate: "2026-06-30",
                stocks: [
                    DisclosedFundStock(
                        code: "600000",
                        name: "共同股票",
                        weightPercent: 10,
                        industryCode: "01",
                        industryName: "电子"
                    ),
                    DisclosedFundStock(
                        code: "600001",
                        name: "甲股票",
                        weightPercent: 5,
                        industryCode: "02",
                        industryName: "通信"
                    )
                ]
            ),
            FundDisclosure(
                fundCode: "B",
                disclosureDate: "2026-06-30",
                stocks: [
                    DisclosedFundStock(
                        code: "600000",
                        name: "共同股票",
                        weightPercent: 8,
                        industryCode: "01",
                        industryName: "电子"
                    )
                ]
            )
        ]
        let snapshot = PortfolioIntelligenceAnalyzer.makeSnapshot(
            holdings: holdings,
            disclosures: disclosures,
            profiles: [],
            updatedAt: date("2026-07-28 12:00")
        )
        try expect(snapshot.stockExposures.first?.code == "600000", "跨基金同一股票应合并")
        try expect(
            abs((snapshot.stockExposures.first?.amount ?? 0) - 9_200) < 0.0001,
            "股票暴露金额应按基金市值和披露权重折算"
        )
        try expect(
            abs((snapshot.industryExposures.first?.portfolioPercent ?? 0) - 9.2) < 0.0001,
            "行业暴露应按组合总资产计算"
        )
        try expect(snapshot.stockExposures.first?.fundCount == 2, "应统计暴露该股票的基金数量")
        try expect(
            abs((snapshot.overlaps.first?.overlapPercent ?? 0) - 8) < 0.0001,
            "基金重合度应取共同股票权重较小值"
        )
        let official = BenchmarkResolver.resolve(
            fundCode: "000000",
            fundName: "通信ETF联接",
            fundType: "指数型-股票",
            officialBenchmark: "中证全指通信设备指数收益率*95%",
            indexCode: "931160",
            indexName: "中证全指通信设备指数"
        )
        try expect(official.matchSource == .officialIndex, "有官方跟踪指数时应优先采用")
        try expect(official.matchedBenchmarkCode == "931160", "应保留官方指数代码")
        let composite = BenchmarkResolver.resolve(
            fundCode: "A",
            fundName: "主动混合",
            fundType: "混合型-灵活",
            officialBenchmark: "沪深300指数收益率*50%+中国债券综合全价指数收益率*50%",
            indexCode: "--",
            indexName: "--"
        )
        try expect(composite.matchSource == .officialBenchmark, "无跟踪指数时应采用基金合同基准")
        try expect(
            composite.matchedBenchmarkName.contains("中国债券综合全价指数"),
            "复合合同基准不得简化为单一沪深300"
        )
        let inferred = BenchmarkResolver.resolve(
            fundCode: "X",
            fundName: "中证500增强",
            fundType: "指数增强",
            officialBenchmark: "",
            indexCode: nil,
            indexName: nil
        )
        try expect(inferred.matchedBenchmarkName == "中证500", "无官方字段时应从基金类型和名称匹配")
    }

    private static func testPortfolioBenchmarkAnalytics() throws {
        let holdings = [
            Holding(code: "A", name: "主动混合", marketValue: 60_000, holdingProfit: 0),
            Holding(code: "B", name: "科技指数", marketValue: 40_000, holdingProfit: 0)
        ]
        let profiles = [
            BenchmarkResolver.resolve(
                fundCode: "A",
                fundName: "主动混合",
                fundType: "混合型-灵活",
                officialBenchmark: "沪深300指数收益率*50%+中国债券综合全价指数收益率*50%",
                indexCode: "--",
                indexName: "--"
            ),
            BenchmarkResolver.resolve(
                fundCode: "B",
                fundName: "科技指数",
                fundType: "指数型-股票",
                officialBenchmark: "",
                indexCode: "931160",
                indexName: "中证全指通信设备指数"
            )
        ]
        let configuration = PortfolioBenchmarkPlanner.makeConfiguration(
            holdings: holdings,
            profiles: profiles,
            generatedAt: date("2026-07-28 12:00")
        )
        try expect(
            abs(configuration.components.reduce(0) { $0 + $1.weightPercent } - 100) < 0.0001,
            "组合定制基准权重必须归一到 100%"
        )
        let bond = configuration.components.first { $0.assetClass == .bonds }
        try expect(abs((bond?.weightPercent ?? 0) - 30) < 0.0001, "复合基准中的债券权重应乘以基金仓位")
        let technology = configuration.components.first { $0.assetClass == .growthTechnology }
        try expect(abs((technology?.weightPercent ?? 0) - 40) < 0.0001, "行业指数应归入成长科技")
        try expect(technology?.quoteProxyName == "科创50", "不可报价行业指数应明确使用行情代理")

        let snapshot = PortfolioBenchmarkCalculator.makeSnapshot(
            holdings: holdings,
            estimatePercents: ["A": 1, "B": 2],
            configuration: configuration,
            marketChanges: ["sh000300": 0.5, "sh000688": 1.5],
            broadBenchmarkReturn: 0.5,
            updatedAt: date("2026-07-28 12:00")
        )
        try expect(abs(snapshot.portfolioReturnPercent - 1.4) < 0.0001, "组合收益率应按持仓金额加权")
        try expect(abs(snapshot.customBenchmarkReturnPercent - 0.75) < 0.0001, "定制基准应计入可报价成分")
        try expect(abs(snapshot.customExcessReturnPercent - 0.65) < 0.0001, "应计算相对定制基准的超额")
        try expect(
            snapshot.stressResults.first?.estimatedAssetChange ?? 0 < 0,
            "压力情景应给出组合资产损失金额"
        )
    }

    private static func testMarketFundFlowParser() throws {
        let liveSchema = """
        4|-24693150251.6340|zhishu_000001|上证指数|3813.315|-0.0116500|sh000001,\
        6|-57409126488.4800|zhishu_399106|深证成指|13509.679|-0.0451700|sz399001,\
        3|-7351714519.7200|hs300|沪深300|4569.524|-0.0282600|sh000300
        """
        let parsed = MarketFundFlowParser.parseFlow(from: liveSchema)
        try expect(
            parsed?.shanghaiNetInflow == -24_693_150_251.634,
            "应按新浪现行字段结构解析沪市净流入"
        )
        try expect(
            parsed?.shenzhenNetInflow == -57_409_126_488.48,
            "应解析深市净流入"
        )
        try expect(
            abs((parsed?.marketNetInflow ?? 0) - -82_102_276_740.114) < 0.001,
            "沪深市场净流入应为两市场合计"
        )
        let timestamp = try JSONEncoder().encode("1785222100")
        try expect(
            MarketFundFlowParser.parseTimestamp(from: timestamp) != nil,
            "应解析供应商更新时间"
        )
    }

    private static func testImportValueParser() throws {
        try expect(ImportValueParser.number(from: "¥41,810.02") == 41_810.02, "应解析货币分隔符")
        try expect(ImportValueParser.number(from: "￥1.030.07") == 1_030.07, "应修复多小数点 OCR")
        try expect(ImportValueParser.number(from: "一237.41") == -237.41, "应修复中文横线负号")
    }

    private static func testEstimateCalibration() throws {
        try expect(
            EstimateCalibrationRules.boundedError(actualPercent: 20, rawPercent: 1) == 5,
            "极端误差应限幅"
        )
        try expect(
            abs(EstimateCalibrationRules.adjustment(errors: [1]) - 0.2) < 0.0001,
            "早期样本应降低置信度"
        )
        try expect(
            EstimateCalibrationRules.adjustment(errors: Array(repeating: 5, count: 10)) == 2,
            "校准调整应限制在两个百分点"
        )
    }

    private static func testPersistence() throws {
        struct Fixture: Codable, Equatable {
            let name: String
            let capturedAt: Date
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FundNotchTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("fixture.json")
        let fixture = Fixture(name: "今日基金", capturedAt: Date(timeIntervalSince1970: 1_700_000_000))
        try PersistenceStore.save(fixture, to: url, dateEncodingStrategy: .iso8601)
        let decoded = try PersistenceStore.load(
            Fixture.self,
            from: url,
            dateDecodingStrategy: .iso8601
        )
        try expect(decoded == fixture, "JSON 持久化应可无损往返")
    }

    private static func testFundImportantEvents() throws {
        try expect(
            FundImportantEventClassifier.classify(
                title: "关于暂停申购、赎回、转换及定投业务的公告",
                category: 5
            )?.severity == .critical,
            "暂停赎回应归为紧急申赎事件"
        )
        try expect(
            FundImportantEventClassifier.classify(
                title: "关于增聘基金经理的公告",
                category: 4
            )?.kind == .manager,
            "基金经理变更应被保留"
        )
        try expect(
            FundImportantEventClassifier.classify(
                title: "2026年第2季度报告",
                category: 3
            )?.kind == .periodicReport,
            "定期报告应被保留为关注事件"
        )
        try expect(
            FundImportantEventClassifier.classify(
                title: "关于终止某代销机构办理销售业务的公告",
                category: 5
            ) == nil,
            "代销渠道变化不应进入重要事件"
        )
        try expect(
            FundImportantEventClassifier.classify(
                title: "直销电子交易系统维护公告",
                category: 6
            ) == nil,
            "系统维护公告不应进入重要事件"
        )

        let firstEvent = importantEvent(id: "AN1", publishedAt: date("2026-07-28 12:00"))
        let baseline = FundImportantEventMerger.merge(
            fetched: [firstEvent],
            existing: nil,
            now: date("2026-07-28 13:00")
        )
        try expect(baseline.snapshot.events.first?.isRead == true, "首次同步历史公告应作为已读基线")
        try expect(baseline.newNotifiableEvents.isEmpty, "首次同步不应发送系统通知")

        let secondEvent = importantEvent(id: "AN2", publishedAt: date("2026-07-29 10:00"))
        let update = FundImportantEventMerger.merge(
            fetched: [
                firstEvent,
                secondEvent,
                importantEvent(id: "AN-OLD", publishedAt: date("2026-06-01 10:00"))
            ],
            existing: baseline.snapshot,
            now: date("2026-07-29 10:30")
        )
        try expect(update.snapshot.events.first(where: { $0.id == "AN2" })?.isRead == false, "新公告应标为未读")
        try expect(update.snapshot.events.first(where: { $0.id == "AN-OLD" })?.isRead == true, "迟到的历史公告应自动作为已读")
        try expect(update.newNotifiableEvents.map(\.id) == ["AN2"], "新重要公告应且仅应通知一次")

        var readSnapshot = update.snapshot
        if let index = readSnapshot.events.firstIndex(where: { $0.id == "AN2" }) {
            readSnapshot.events[index].isRead = true
        }
        let repeated = FundImportantEventMerger.merge(
            fetched: [firstEvent, secondEvent],
            existing: readSnapshot,
            now: date("2026-07-29 11:00")
        )
        try expect(repeated.snapshot.events.first(where: { $0.id == "AN2" })?.isRead == true, "刷新应保留已读状态")
        try expect(repeated.newNotifiableEvents.isEmpty, "相同公告刷新不应重复通知")
    }

    private static func testAlipayTransactionParser() throws {
        let lines = [
            RecognizedLine(text: "买入成功", x: 0.5, y: 0.92),
            RecognizedLine(text: "示例成长混合C", x: 0.5, y: 0.82),
            RecognizedLine(text: "基金代码 000000", x: 0.5, y: 0.76),
            RecognizedLine(text: "确认金额 1,000.00", x: 0.5, y: 0.62),
            RecognizedLine(text: "确认份额 850.23", x: 0.5, y: 0.54),
            RecognizedLine(text: "确认净值 1.1762", x: 0.5, y: 0.46),
            RecognizedLine(text: "2026年7月29日 14:30", x: 0.5, y: 0.30)
        ]
        let parsed = try unwrap(AlipayTransactionParser.parse(lines: lines), "应识别支付宝买入详情")
        try expect(parsed.kind == .buy, "应识别为买入")
        try expect(parsed.fundCode == "000000", "应识别基金代码")
        try expect(parsed.confirmedAmount == 1_000, "应识别确认金额")
        try expect(parsed.confirmedShares == 850.23, "应识别确认份额")
        try expect(parsed.tradeDate == "2026-07-29 14:30", "应标准化交易时间")
    }

    private static func testHoldingMigration() throws {
        let legacy = Data(
            #"{"code":"000000","name":"示例成长混合C","marketValue":10000,"holdingProfit":500}"#
                .utf8
        )
        let holding = try JSONDecoder().decode(Holding.self, from: legacy)
        try expect(
            holding.shares == nil && holding.costAmount == nil && holding.marketValue == 10_000,
            "旧版持仓 JSON 应无损迁移到可选份额和成本字段"
        )
    }

    private static func testTransactionPlanner() throws {
        let holding = Holding(
            code: "000000",
            name: "示例成长混合C",
            marketValue: 10_000,
            holdingProfit: 500
        )
        let buy = transaction(kind: .buy, amount: 1_000, date: "2026-07-29")
        let plan = FundTransactionPlanner.makePlan(
            imported: [buy, buy],
            existing: [],
            holdings: [holding]
        )
        try expect(plan.duplicateCount == 1, "同批重复交易应去重")
        try expect(plan.nextHoldings.first?.marketValue == 11_000, "买入应增加持仓金额")
        try expect(plan.nextHoldings.first?.shares == nil, "未知基线份额不得被增量交易当作总份额")

        let baselinePlan = FundTransactionPlanner.makePlan(
            imported: [buy],
            existing: [],
            holdings: [holding],
            baselineCapturedAt: date("2026-07-29 18:00")
        )
        try expect(baselinePlan.changes.isEmpty, "快照当日交易应跳过以避免重复计算")
    }

    private static func date(_ value: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: value)!
    }

    private static func alert(feedback: ClientAlertFeedback) -> ClientAlert {
        ClientAlert(
            id: UUID(),
            createdAt: date("2026-07-28 14:00"),
            kind: .rapidDrop,
            severity: .important,
            title: "测试",
            summary: "测试",
            impact: "测试",
            condition: "测试",
            fundCode: "000001",
            fundName: "测试基金",
            dedupeKey: UUID().uuidString,
            isRead: false,
            triggerEstimatePercent: -1,
            triggerPortfolioProfit: -100,
            feedback: feedback
        )
    }

    private static func transaction(
        kind: FundTransactionKind,
        amount: Double,
        date: String
    ) -> FundTransaction {
        FundTransaction(
            id: UUID(),
            dedupeKey: "000000|\(kind.rawValue)|\(date)|\(amount)",
            importedAt: Date(),
            tradeDate: date,
            code: "000000",
            name: "示例成长混合C",
            kind: kind,
            confirmedAmount: amount,
            confirmedShares: nil,
            confirmedNAV: nil,
            fee: nil,
            sourceFileName: "test.png"
        )
    }

    private static func importantEvent(id: String, publishedAt: Date) -> FundImportantEvent {
        FundImportantEvent(
            id: id,
            fundCode: "000000",
            fundName: "测试基金",
            title: "关于增聘基金经理的公告",
            kind: .manager,
            severity: .important,
            publishedAt: publishedAt,
            sourceName: "测试公告",
            sourceURL: nil,
            isRead: false
        )
    }

    private static func disciplineHolding(
        code: String,
        cost: Double,
        returnPercent: Double
    ) -> PortfolioDisciplineHolding {
        PortfolioDisciplineHolding(
            code: code,
            name: "\(code)基金",
            currentValue: cost * (1 + returnPercent / 100),
            costBasis: cost,
            returnPercent: returnPercent
        )
    }

    private static func unwrap<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw LogicTestFailure(description: message) }
        return value
    }
}
