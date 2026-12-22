import Foundation

// MARK: - Novel Text & Metrics Helpers

public enum NovelTextMetadataHelper {
    private static let decimalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        return f
    }()

    public static func formattedCount(_ value: Int) -> String {
        decimalFormatter.string(from: NSNumber(value: max(0, value))) ?? "\(max(0, value))"
    }

    public static func estimatedReadMinutes(textLength: Int) -> Int {
        max(1, Int((Double(max(1, textLength)) / 500.0).rounded()))
    }

    public static func cleanSynopsis(from raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        let stripped = raw
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeBasicEntities(stripped)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func cleanExcerpt(from raw: String) -> String {
        let synopsis = cleanSynopsis(from: raw)
        guard !synopsis.isEmpty else { return "" }
        return synopsis
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeBasicEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
    }
}
