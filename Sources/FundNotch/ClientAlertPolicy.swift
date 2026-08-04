import Foundation

struct ClientAlertPolicy: Sendable {
    let profitCooldown: TimeInterval
    let rapidDropThreshold: Double
    let rapidDropCooldown: TimeInterval
    let driverMoveThreshold: Double
    let driverMoveCooldown: TimeInterval

    static func calibrated(from alerts: [ClientAlert]) -> ClientAlertPolicy {
        func noiseShare(for kind: ClientAlertKind) -> Double? {
            let feedback = alerts
                .filter { $0.kind == kind }
                .compactMap(\.feedback)
                .filter { $0 == .useful || $0 == .noise }
            guard feedback.count >= 3 else { return nil }
            return Double(feedback.filter { $0 == .noise }.count) / Double(feedback.count)
        }

        let profitNoise = noiseShare(for: .profitThreshold) ?? 0.5
        let dropNoise = noiseShare(for: .rapidDrop) ?? 0.5
        let driverNoise = noiseShare(for: .driverMove) ?? 0.5
        return ClientAlertPolicy(
            profitCooldown: (2 * 60 * 60) * (0.75 + profitNoise * 0.5),
            rapidDropThreshold: min(-0.8, max(-1.8, -1 - (dropNoise - 0.5) * 1.6)),
            rapidDropCooldown: (30 * 60) * (0.75 + dropNoise * 0.5),
            driverMoveThreshold: min(9, max(6.5, 7 + (driverNoise - 0.5) * 4)),
            driverMoveCooldown: (60 * 60) * (0.75 + driverNoise * 0.5)
        )
    }

    static func canSettle(
        alert: ClientAlert,
        officialDates: Set<String>
    ) -> Bool {
        guard alert.feedback == .watching, alert.outcome == nil else { return false }
        let calendar = shanghaiCalendar
        let createdDate = dateString(alert.createdAt, calendar: calendar)
        return officialDates.contains { $0 >= createdDate }
    }

    private static var shanghaiCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }

    private static func dateString(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}
