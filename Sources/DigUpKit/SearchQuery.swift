import Foundation

/// The search field is the source of truth for both typed operators and the Mac sidebar.
/// The caller removes a leading code: first to choose the index.
public struct SearchQuery: Sendable {
    public let text: String              // plain text for the encoder, without operators
    let freeText: String
    public let phrases: [String]
    public let extensions: [String]
    public let folders: [String]
    private let content: [String]        // keep the user's spelling and quotes when editing filters
    public var hasFilters: Bool { !extensions.isEmpty || !folders.isEmpty }

    public init(_ input: String) {
        var words = [String](), free = [String](), quoted = [String]()
        var types = [String](), paths = [String](), content = [String]()
        var rest = input[...]
        while let start = rest.firstIndex(where: { !$0.isWhitespace }) {
            rest = input[start...]
            let key: String?
            if rest.prefix(9).lowercased() == "filetype:" { key = "filetype:" }
            else if rest.prefix(3).lowercased() == "in:" { key = "in:" }
            else { key = nil }
            rest = rest.dropFirst(key?.count ?? 0)
            let value: String
            var exact = false
            if let open = rest.first, open == "\"" || open == "“" {
                rest = rest.dropFirst()
                let close: Character = open == "“" ? "”" : "\""
                var decoded = ""
                while let end = rest.firstIndex(of: close) {
                    decoded += rest[..<end]
                    rest = rest[end...].dropFirst()
                    if rest.first != close {
                        exact = true
                        break
                    }
                    decoded.append(close)
                    rest = rest.dropFirst()
                }
                if !exact {
                    decoded += rest
                    rest = rest[rest.endIndex...]
                }
                value = decoded
            } else {
                let end = rest.firstIndex(where: \.isWhitespace) ?? rest.endIndex
                value = String(rest[..<end])
                rest = rest[end...]
            }
            switch key {
            case "filetype:":
                for item in value.split(separator: ",", omittingEmptySubsequences: false) {
                    let ext = String(item.drop(while: { $0 == "." })).lowercased()
                    if !types.contains(ext) { types.append(ext) }
                }
            case "in:":
                if !paths.contains(value) { paths.append(value) }
            default:
                content.append(String(input[start..<rest.startIndex]))
                guard !value.allSatisfy(\.isWhitespace) else { continue }
                words.append(value)
                if exact { quoted.append(value) } else { free.append(value) }
            }
        }
        self.content = content
        text = words.joined(separator: " ")
        freeText = free.joined(separator: " ")
        phrases = quoted
        extensions = types
        folders = paths
    }

    public func replacingFilters(extensions: [String], folders: [String]) -> String {
        var parts = content
        if !extensions.isEmpty { parts.append("filetype:" + extensions.joined(separator: ",")) }
        for folder in folders {
            if folder.contains(where: \.isWhitespace) || folder.contains("\"") {
                let escaped = folder.replacingOccurrences(of: "\"", with: "\"\"")
                parts.append("in:\"\(escaped)\"")
            } else {
                parts.append("in:\(folder)")
            }
        }
        return parts.joined(separator: " ")
    }
}

/// Parameterized constraints shared by the vector gate, keyword lookup and filter-only browsing.
struct QueryScope {
    var sql: String
    var values: [SQLValue]
    var segments: String { sql.isEmpty ? "" : " AND s.file IN (SELECT id FROM files WHERE 1\(sql))" }

    init(_ query: SearchQuery, base: String, bindings: [SQLValue], kinds: Set<FileKind>?) {
        sql = base
        values = bindings
        if let kinds {
            let names = kinds.map(\.rawValue)
            sql += " AND kind IN (" + names.map { _ in "?" }.joined(separator: ",") + ")"
            values += names.map(SQLValue.text)
        }
        if !query.folders.isEmpty {
            let ranges = query.folders.filter { !$0.isEmpty }.flatMap {
                let path = ($0 as NSString).expandingTildeInPath
                return IndexStore.pathRanges(under: URL(fileURLWithPath: path).standardizedFileURL.path)
            }
            sql += ranges.isEmpty ? " AND 0" : " AND (" + ranges.map { _ in "(path >= ? AND path < ?)" }
                .joined(separator: " OR ") + ")"
            values += ranges.flatMap { [.text($0.from), .text($0.to)] }
        }
        if !query.extensions.isEmpty {
            let types = query.extensions.filter { !$0.isEmpty && !$0.contains("/") }
            sql += types.isEmpty ? " AND 0" : " AND (" + types.map { _ in "substr(path, -length(?)) = ? COLLATE NOCASE" }
                .joined(separator: " OR ") + ")"
            values += types.flatMap { [.text("." + $0), .text("." + $0)] }
        }
    }
}

/// FTS narrows the search but stems words and ignores punctuation. Check the original text before
/// accepting a file. Whitespace may wrap across lines, including in text extracted from a PDF.
struct QuotedPhrase {
    private let expression: NSRegularExpression
    let usesFTS: Bool
    let predicate: String
    let bindings: [SQLValue]

    init(_ phrase: String) throws {
        let parts = phrase.split(whereSeparator: \.isWhitespace).map(String.init)
        let literal = parts.map(NSRegularExpression.escapedPattern(for:)).joined(separator: #"\s+"#)
        let word = #"[\p{L}\p{M}\p{N}]"#
        func isIdeograph(_ scalar: Unicode.Scalar) -> Bool {
            (0x3040...0x30ff).contains(scalar.value) || (0x3400...0x9fff).contains(scalar.value)
        }
        // Each edge is independent. In “量化设计 Agent”, the Chinese text can be inside
        // a longer run, but the final word still has to end after "Agent".
        func needsBoundary(_ edge: Character?) -> Bool {
            guard let edge, edge.isLetter || edge.isNumber else { return false }
            return !edge.unicodeScalars.contains(where: isIdeograph)
        }
        let prefix = needsBoundary(parts.first?.first) ? "(?<!\(word))" : ""
        let suffix = needsBoundary(parts.last?.last) ? "(?!\(word))" : ""
        expression = try NSRegularExpression(pattern: prefix + literal + suffix, options: .caseInsensitive)

        // unicode61 stores an entire run of ideographs as one token. A substring in such
        // a run (or punctuation alone) can't be retrieved by an FTS phrase.
        let ideographs = phrase.unicodeScalars.contains(where: isIdeograph)
        usesFTS = !ideographs && phrase.contains(where: { $0.isLetter || $0.isNumber })
        if !usesFTS {
            // Use one literal run so the SQL prefilter never imposes exact whitespace
            // or SQLite's ASCII-only case folding on the full phrase.
            let runs = phrase.split { $0.isWhitespace || $0.isCased }
            let key = runs.max(by: { $0.count < $1.count }).map(String.init) ?? ""
            predicate = "instr(CASE WHEN s.kind = 'name' THEN fts.name ELSE coalesce(fts.original, fts.body) END, ?) > 0"
            bindings = [.text(key)]
        } else {
            predicate = "fts MATCH ?"
            let escaped = SearchText.normalized(phrase).replacingOccurrences(of: "\"", with: "\"\"")
            bindings = [.text("\"\(escaped)\"")]
        }
    }

    func range(in text: String) -> Range<String.Index>? {
        guard let hit = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return Range(hit.range, in: text)
    }
}
