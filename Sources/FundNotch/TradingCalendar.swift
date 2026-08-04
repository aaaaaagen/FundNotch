import Foundation

enum TradingSessionState: Sendable, Equatable {
    case trading
    case breakTime
    case waiting
    case closed(String)

    var title: String {
        switch self {
        case .trading: "盘中估值"
        case .breakTime: "午间休市"
        case .waiting: "等待净值"
        case let .closed(reason): "休市 · \(reason)"
        }
    }

    var allowsIntradayRefresh: Bool {
        if case .closed = self { return false }
        return true
    }

    var isClosed: Bool {
        if case .closed = self { return true }
        return false
    }
}

struct TradingCalendar {
    static let supportedHolidayYears: Set<Int> = [2026]

    private static let shanghaiTimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
    private static let closedDates: Set<String> = [
        "2026-01-01", "2026-01-02",
        "2026-02-16", "2026-02-17", "2026-02-18", "2026-02-19", "2026-02-20", "2026-02-23",
        "2026-04-06",
        "2026-05-01", "2026-05-04", "2026-05-05",
        "2026-06-19",
        "2026-09-25",
        "2026-10-01", "2026-10-02", "2026-10-05", "2026-10-06", "2026-10-07"
    ]

    static func state(now: Date = Date()) -> TradingSessionState {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = shanghaiTimeZone
        let weekday = calendar.component(.weekday, from: now)
        guard (2...6).contains(weekday) else { return .closed("周末") }

        let year = calendar.component(.year, from: now)
        guard supportedHolidayYears.contains(year) else {
            // 未维护年份宁可停止盘中估值，也不要把法定休市日误报为交易日。
            return .closed("交易日历待更新")
        }

        if closedDates.contains(dateFormatter.string(from: now)) {
            return .closed("节假日")
        }

        let minutesSinceMidnight =
            calendar.component(.hour, from: now) * 60 +
            calendar.component(.minute, from: now)
        if ((9 * 60 + 25)...(11 * 60 + 35)).contains(minutesSinceMidnight) ||
            ((12 * 60 + 55)...(15 * 60 + 5)).contains(minutesSinceMidnight) {
            return .trading
        }
        if ((11 * 60 + 35)..<(12 * 60 + 55)).contains(minutesSinceMidnight) {
            return .breakTime
        }
        return .waiting
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = shanghaiTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
