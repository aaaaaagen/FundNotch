import Foundation

enum ImportValueParser {
    static func number(from text: String) -> Double? {
        var filtered = text
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "一", with: "-")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "＋", with: "+")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        filtered = String(filtered.filter {
            $0.isNumber || $0 == "." || $0 == "-" || $0 == "+"
        })
        let dotCount = filtered.filter { $0 == "." }.count
        if dotCount > 1, let lastDot = filtered.lastIndex(of: ".") {
            let integerPart = filtered[..<lastDot].replacingOccurrences(of: ".", with: "")
            let decimalPart = filtered[filtered.index(after: lastDot)...]
            filtered = "\(integerPart).\(decimalPart)"
        }
        return Double(filtered)
    }
}
