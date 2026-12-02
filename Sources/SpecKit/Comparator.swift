import Foundation

/// Compares projection text as defined in `Specs/README.md`:
/// columns are separated by two or more spaces, `*` in an expected cell matches any value.
public enum Comparator {
    /// Splits a line into trimmed cells on runs of two or more whitespace characters.
    public static func cells(_ line: String) -> [String] {
        line.split(separator: /\s{2,}/)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public static func lineMatches(expected: String, actual: String) -> Bool {
        let e = cells(expected)
        let a = cells(actual)
        guard e.count == a.count else { return false }
        return zip(e, a).allSatisfy { $0 == "*" || $0 == $1 }
    }

    public static func matches(expected: [String], actual: [String]) -> Bool {
        expected.count == actual.count
            && zip(expected, actual).allSatisfy { lineMatches(expected: $0, actual: $1) }
    }

    /// Readable line-by-line diff: `  ` = match, `- ` = expected, `+ ` = actual.
    public static func diff(expected: [String], actual: [String]) -> String {
        var out: [String] = []
        for i in 0..<max(expected.count, actual.count) {
            let e = i < expected.count ? expected[i] : nil
            let a = i < actual.count ? actual[i] : nil
            switch (e, a) {
            case let (e?, a?) where lineMatches(expected: e, actual: a):
                out.append("  \(a)")
            case let (e, a):
                if let e { out.append("- \(e)") }
                if let a { out.append("+ \(a)") }
            }
        }
        if out.isEmpty { out.append("  (empty)") }
        return out.joined(separator: "\n")
    }
}
