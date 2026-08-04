import Foundation

enum ClientAlertKind: String, Codable, Sendable {
    case profitThreshold
    case rapidDrop
    case driverMove
    case takeProfit
    case fundDrawdown
    case portfolioDrawdown
    case positionLimit
}

enum ClientAlertSeverity: String, Codable, Sendable {
    case important
    case attention
}

enum ClientAlertFeedback: String, Codable, Sendable {
    case useful
    case noise
    case watching
}

struct ClientAlertOutcome: Codable, Sendable {
    let evaluatedAt: Date
    let changeAfterAlert: Double?
    let maximumAdverseMove: Double?
    let portfolioImpact: Double
    let recovered: Bool
}

struct ClientAlert: Codable, Identifiable, Sendable {
    let id: UUID
    let createdAt: Date
    let kind: ClientAlertKind
    let severity: ClientAlertSeverity
    let title: String
    let summary: String
    let impact: String
    let condition: String
    let fundCode: String?
    let fundName: String?
    let dedupeKey: String
    var isRead: Bool
    var triggerEstimatePercent: Double? = nil
    var triggerPortfolioProfit: Double? = nil
    var triggerHoldingReturnPercent: Double? = nil
    var triggerPortfolioReturnPercent: Double? = nil
    var feedback: ClientAlertFeedback? = nil
    var outcome: ClientAlertOutcome? = nil
}
