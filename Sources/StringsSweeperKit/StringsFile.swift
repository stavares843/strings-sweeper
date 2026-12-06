import Foundation

/// Reads and edits `.strings` files.
///
/// Keys come from `PropertyListSerialization`, so they are exactly what Foundation
/// sees at runtime. A small tokenizer finds where each entry sits in the text so
/// removal can cut just those entries and leave comments, other entries, blank
/// lines and the trailing newline alone.
enum StringsFile {
    enum TextEncoding {
        case utf8, utf8BOM, utf16BigEndian, utf16LittleEndian
    }

    struct Entry {
        let key: String
        /// Character range to delete when the entry is removed.
        let range: Range<Int>
    }

    static func keys(in data: Data, path: String) throws -> [String] {
        let (text, _) = try decode(data, path: path)
        let entries = try parseEntries(Array(text), path: path)
        if entries.isEmpty { return [] }

        let plistKeys = try propertyListKeys(data, path: path)
        guard plistKeys == Set(entries.map(\.key)) else {
            throw SweeperError.invalidFormat(path: path, reason: "could not match every entry to a key")
        }
        return Array(plistKeys)
    }

    static func removing(_ keys: Set<String>, from data: Data, path: String) throws -> Data {
        let (text, encoding) = try decode(data, path: path)
        let chars = Array(text)
        let ranges = try parseEntries(chars, path: path)
            .filter { keys.contains($0.key) }
            .map(\.range)
            .sorted { $0.lowerBound < $1.lowerBound }

        var result = ""
        var position = 0
        for range in ranges where range.lowerBound >= position {
            result += String(chars[position..<range.lowerBound])
            position = range.upperBound
        }
        result += String(chars[position...])
        return encode(result, as: encoding)
    }

    // MARK: - Encoding

    static func decode(_ data: Data, path: String) throws -> (String, TextEncoding) {
        let bytes = [UInt8](data.prefix(3))
        let decoded: (String?, TextEncoding)
        if bytes.starts(with: [0xFE, 0xFF]) {
            decoded = (String(data: data.dropFirst(2), encoding: .utf16BigEndian), .utf16BigEndian)
        } else if bytes.starts(with: [0xFF, 0xFE]) {
            decoded = (String(data: data.dropFirst(2), encoding: .utf16LittleEndian), .utf16LittleEndian)
        } else if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            decoded = (String(data: data.dropFirst(3), encoding: .utf8), .utf8BOM)
        } else {
            decoded = (String(data: data, encoding: .utf8), .utf8)
        }
        guard let text = decoded.0 else {
            throw SweeperError.invalidFormat(path: path, reason: "unknown text encoding")
        }
        return (text, decoded.1)
    }

    static func encode(_ text: String, as encoding: TextEncoding) -> Data {
        switch encoding {
        case .utf8:
            return Data(text.utf8)
        case .utf8BOM:
            return Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)
        case .utf16BigEndian:
            return Data([0xFE, 0xFF]) + (text.data(using: .utf16BigEndian) ?? Data())
        case .utf16LittleEndian:
            return Data([0xFF, 0xFE]) + (text.data(using: .utf16LittleEndian) ?? Data())
        }
    }

    // MARK: - Parsing

    static func propertyListKeys(_ data: Data, path: String) throws -> Set<String> {
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw SweeperError.invalidFormat(path: path, reason: "PropertyListSerialization could not parse it")
        }
        guard let dictionary = object as? [String: Any] else {
            throw SweeperError.invalidFormat(path: path, reason: "not a key/value list")
        }
        return Set(dictionary.keys)
    }

    static func parseEntries(_ c: [Character], path: String) throws -> [Entry] {
        var i = 0
        var entries: [Entry] = []

        func fail(_ reason: String) -> SweeperError {
            let line = c[0..<min(i, c.count)].filter(\.isNewline).count + 1
            return .invalidFormat(path: path, reason: "\(reason) on line \(line)")
        }

        func skipTrivia() throws {
            while i < c.count {
                if c[i].isWhitespace {
                    i += 1
                } else if c[i] == "/", i + 1 < c.count, c[i + 1] == "/" {
                    while i < c.count, !c[i].isNewline { i += 1 }
                } else if c[i] == "/", i + 1 < c.count, c[i + 1] == "*" {
                    i += 2
                    while i < c.count, !(c[i] == "*" && i + 1 < c.count && c[i + 1] == "/") { i += 1 }
                    guard i < c.count else { throw fail("unterminated comment") }
                    i += 2
                } else {
                    return
                }
            }
        }

        func token() throws -> (raw: String, quoted: Bool) {
            guard i < c.count else { throw fail("unexpected end of file") }
            if c[i] == "\"" {
                i += 1
                let start = i
                while i < c.count, c[i] != "\"" {
                    if c[i] == "\\" { i += 1 }
                    i += 1
                }
                guard i < c.count else { throw fail("unterminated string") }
                let raw = String(c[start..<i])
                i += 1
                return (raw, true)
            }
            let start = i
            while i < c.count, isUnquotedTokenCharacter(c[i]) { i += 1 }
            guard i > start else { throw fail("unexpected character '\(c[i])'") }
            return (String(c[start..<i]), false)
        }

        while true {
            try skipTrivia()
            if i >= c.count { break }
            let start = i
            let key = try token()
            try skipTrivia()
            if i < c.count, c[i] == "=" {
                i += 1
                try skipTrivia()
                _ = try token()
                try skipTrivia()
            }
            guard i < c.count, c[i] == ";" else { throw fail("missing ';'") }
            i += 1
            let decodedKey = key.quoted ? try unescape(key.raw, path: path) : key.raw
            entries.append(Entry(key: decodedKey, range: removalRange(start..<i, in: c)))
        }
        return entries
    }

    /// Widens an entry to its whole line when nothing else shares that line.
    static func removalRange(_ entry: Range<Int>, in c: [Character]) -> Range<Int> {
        var start = entry.lowerBound
        while start > 0, c[start - 1] == " " || c[start - 1] == "\t" { start -= 1 }
        var end = entry.upperBound
        while end < c.count, c[end] == " " || c[end] == "\t" { end += 1 }

        let ownsLineStart = start == 0 || c[start - 1].isNewline
        let ownsLineEnd = end == c.count || c[end].isNewline
        guard ownsLineStart, ownsLineEnd else { return entry }
        return start..<min(end + 1, c.count)
    }

    static func isUnquotedTokenCharacter(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber || "_$+/:.-".contains(ch))
    }

    /// Lets Foundation decode the escapes so keys match what it returns.
    static func unescape(_ raw: String, path: String) throws -> String {
        let snippet = Data("\"\(raw)\" = \"\";".utf8)
        guard let key = try propertyListKeys(snippet, path: path).first else {
            throw SweeperError.invalidFormat(path: path, reason: "bad key \"\(raw)\"")
        }
        return key
    }
}
