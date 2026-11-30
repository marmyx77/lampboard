// Ported from Paperclip (github.com/paperclipai/paperclip), ui/src/lib/artifact-card-data.ts and
// ui/src/lib/csv-preview.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: it reads
// bytes that are kept here and asks no address. See Ported/PAPERCLIP.md.
import Foundation

/// The first rows of a table an agent delivered (A-W13), bounded in rows, columns and bytes.
public struct CsvPreview: Sendable, Equatable {
    public static let maxBytes = 1024 * 1024
    public static let maxRows = 200
    public static let maxColumns = 50

    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case tooLarge, tooManyColumns, malformed
        public var description: String {
            switch self {
            case .tooLarge: return "CSV is too large to preview. Open the file to see it."
            case .tooManyColumns: return "CSV has too many columns to preview. Open the file to see it."
            case .malformed: return "CSV could not be previewed. Open the file to see it."
            }
        }
    }

    public var columns: [String] = []
    public var rows: [[String]] = []
    public var isTruncated = false

    public init(columns: [String], rows: [[String]], isTruncated: Bool) { (self.columns, self.rows, self.isTruncated) = (columns, rows, isTruncated) }

    // theirs: ui/src/lib/csv-preview.ts#isCsvFile at dadbc495
    public static func isCsv(name: String?, type: String? = nil) -> Bool {
        (name ?? "").lowercased().hasSuffix(".csv") || (type ?? "").split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } == "text/csv"
    }

    // theirs: ui/src/lib/artifact-card-data.ts#parseArtifactCsv at dadbc495
    /// RFC 4180's quotes, CRLF, lines within a cell, a byte order mark.
    public init(_ data: Data) throws {
        guard data.count <= Self.maxBytes else { throw Refusal.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw Refusal.malformed }
        var reader = Reader()
        let all = Array(text.unicodeScalars), input = all.first == "\u{FEFF}" ? all[1...] : all[...]
        try reader.read(input)
        self.init(columns: reader.records.first ?? [], rows: Array(reader.records.dropFirst().prefix(Self.maxRows)), isTruncated: reader.records.count > Self.maxRows + 1)
    }

    /// Scalars, and not characters: CR and LF are one of those.
    private struct Reader {
        var records: [[String]] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var isQuoted = false, wasClosed = false

        mutating func endField() throws {
            row.append(String(field))
            if row.count > CsvPreview.maxColumns { throw Refusal.tooManyColumns }
            field = .init()
            wasClosed = false
        }

        mutating func read(_ input: ArraySlice<Unicode.Scalar>) throws {
            var i = input.startIndex
            func next() -> Unicode.Scalar? { i + 1 < input.endIndex ? input[i + 1] : nil }
            while i < input.endIndex {
                let c = input[i]
                if isQuoted {
                    if c == "\"", next() == "\"" { field.append(c); i += 1 } else if c == "\"" { (isQuoted, wasClosed) = (false, true) } else { field.append(c) }
                } else if c == "," {
                    try endField()
                } else if c == "\n" || c == "\r" {
                    try endField()
                    records.append(row)
                    row = []
                    if c == "\r", next() == "\n" { i += 1 }
                    if records.count > CsvPreview.maxRows + 1 { return }
                } else if c == "\"", field.isEmpty, !wasClosed {
                    isQuoted = true
                } else {
                    if wasClosed || c == "\"" { throw Refusal.malformed }
                    field.append(c)
                }
                i += 1
            }
            if isQuoted { throw Refusal.malformed }
            if !field.isEmpty || !row.isEmpty || wasClosed {
                try endField()
                records.append(row)
            }
        }
    }
}
