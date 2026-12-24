import Foundation

/// Numbers written by a page. Converting a Double that is too large (or "inf") to Int stops the app, and so
/// does adding to a number at the edge of Int, so anything implausible counts as absent.
enum PageNumber {
    static func int(_ value: Double?, max limit: Int) -> Int? {
        guard let value, value.isFinite, value >= 0, value <= Double(limit) else { return nil }
        return Int(value)
    }

    static func int(_ text: String?, in range: ClosedRange<Int>) -> Int? {
        guard let text, let value = Int(text), range.contains(value) else { return nil }
        return value
    }
}
