import Foundation

enum RecommendationRules {
    static let invalidationDescription = "连续两日收盘低于20日均线"

    static func subsequentSessionIndices(signalDate: String, dates: [String]) -> [Int] {
        dates.indices.filter { dates[$0] > signalDate }
    }

    static func priceRuleInvalidated(indices: [Int], closes: [Double]) -> Bool {
        var consecutiveBelow = 0
        for index in indices {
            guard index >= 19, closes.indices.contains(index) else { continue }
            let movingAverage = closes[(index - 19)...index].reduce(0, +) / 20
            if closes[index] < movingAverage {
                consecutiveBelow += 1
                if consecutiveBelow >= 2 { return true }
            } else {
                consecutiveBelow = 0
            }
        }
        return false
    }

    static func maximumDrawdown(basePrice: Double, indices: [Int], closes: [Double]) -> Double {
        var peak = basePrice
        var maximumDrawdown = 0.0
        for index in indices where closes.indices.contains(index) {
            let close = closes[index]
            peak = max(peak, close)
            guard peak > 0 else { continue }
            maximumDrawdown = min(maximumDrawdown, (close / peak - 1) * 100)
        }
        return maximumDrawdown
    }
}
