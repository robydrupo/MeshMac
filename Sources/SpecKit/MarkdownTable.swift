import Foundation

/// Reads the first pipe table of a Markdown file (used by `Specs/codec/*.md`).
public enum MarkdownTable {
    public struct Row: Sendable, Equatable {
        /// 1-based line in the file.
        public var line: Int
        public var cells: [String: String]

        public init(line: Int, cells: [String: String]) {
            self.line = line
            self.cells = cells
        }

        public subscript(_ column: String) -> String { cells[column] ?? "" }
    }

    /// Rows of the first table, keyed by the header names. Placeholder rows whose first cell is
    /// in italics (`_…_`) are skipped.
    public static func rows(_ text: String) -> [Row] {
        var header: [String]?
        var rows: [Row] = []
        var inTable = false
        for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("|") else {
                if inTable { break }
                continue
            }
            inTable = true
            let cells = split(line)
            if header == nil {
                header = cells
            } else if cells.allSatisfy({ $0.allSatisfy { $0 == "-" || $0 == ":" } }) {
                continue  // separator row
            } else if let header {
                if cells.first?.hasPrefix("_") == true { continue }
                var dict: [String: String] = [:]
                for (name, value) in zip(header, cells) { dict[name] = value }
                rows.append(Row(line: index + 1, cells: dict))
            }
        }
        return rows
    }

    static func split(_ line: String) -> [String] {
        var parts = line.split(separator: "|", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        if parts.first == "" { parts.removeFirst() }
        if parts.last == "" { parts.removeLast() }
        return parts
    }
}
