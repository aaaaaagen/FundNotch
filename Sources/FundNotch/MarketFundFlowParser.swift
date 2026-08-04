import Foundation

struct ParsedMarketFundFlow: Equatable, Sendable {
    let shanghaiNetInflow: Double
    let shenzhenNetInflow: Double

    var marketNetInflow: Double {
        shanghaiNetInflow + shenzhenNetInflow
    }
}

enum MarketFundFlowParser {
    static func parseFlow(from responseData: Data) -> ParsedMarketFundFlow? {
        let payload: String
        if let decoded = try? JSONDecoder().decode(String.self, from: responseData) {
            payload = decoded
        } else if let raw = String(data: responseData, encoding: .utf8) {
            payload = raw
        } else {
            return nil
        }
        return parseFlow(from: payload)
    }

    static func parseFlow(from payload: String) -> ParsedMarketFundFlow? {
        var shanghai: Double?
        var shenzhen: Double?
        for record in payload.split(separator: ",") {
            let fields = record.split(separator: "|", omittingEmptySubsequences: false)
            guard fields.count >= 6,
                  let symbol = fields.last,
                  let value = Double(fields[1]),
                  value.isFinite else { continue }
            switch symbol {
            case "sh000001":
                shanghai = value
            case "sz399001":
                shenzhen = value
            default:
                continue
            }
        }
        guard let shanghai, let shenzhen else { return nil }
        return ParsedMarketFundFlow(
            shanghaiNetInflow: shanghai,
            shenzhenNetInflow: shenzhen
        )
    }

    static func parseTimestamp(from responseData: Data) -> Date? {
        guard let raw = try? JSONDecoder().decode(String.self, from: responseData),
              let seconds = TimeInterval(raw),
              seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}
