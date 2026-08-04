import Foundation

enum EstimateCalibrationRules {
    static func boundedError(actualPercent: Double, rawPercent: Double) -> Double {
        min(max(actualPercent - rawPercent, -5), 5)
    }

    static func adjustment(errors: [Double]) -> Double {
        let recent = Array(errors.suffix(10))
        guard !recent.isEmpty else { return 0 }

        var recencyWeight = 1.0
        var weightedError = 0.0
        var totalWeight = 0.0
        for error in recent.reversed() {
            weightedError += error * recencyWeight
            totalWeight += recencyWeight
            recencyWeight *= 0.82
        }
        guard totalWeight > 0 else { return 0 }
        let confidence = min(1, Double(recent.count) / 5)
        return min(max(weightedError / totalWeight * confidence, -2), 2)
    }
}
