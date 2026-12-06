import Foundation

/// String literals found in a project's source files.
public struct Usage {
    /// Plain string literals (no interpolation), unescaped.
    public var literals: Set<String> = []
    /// Interpolated literals, split into their static parts.
    /// `"Hello \(name)!"` becomes `["Hello ", "!"]`.
    public var interpolations: Set<[String]> = []
    public var sourceFileCount = 0

    public init() {}
}

public enum SourceScanner {
    public static let sourceExtensions: Set<String> = ["swift", "m", "mm", "h", "storyboard", "xib", "plist"]
    public static let skippedDirectories: Set<String> = [".build", "DerivedData", "Pods", "Carthage", "node_modules", ".git"]

    public static func scan(project: String) throws -> Usage {
        let root = URL(fileURLWithPath: project)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw SweeperError.usage("project path is not a directory: \(project)")
        }
        guard FileManager.default.isReadableFile(atPath: root.path) else {
            throw SweeperError.unreadable(project)
        }

        var usage = Usage()
        // The enumerator does not follow symlinked folders, so they are queued here.
        var folders = [root.resolvingSymlinksInPath()]
        var visited: [String] = []
        while let folder = folders.popLast() {
            let folderPath = folder.path
            if visited.contains(where: { folderPath == $0 || folderPath.hasPrefix($0 + "/") }) { continue }
            visited.append(folderPath)
            guard let enumerator = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey]
            ) else { continue }
            scan(enumerator, into: &usage, linkedFolders: &folders)
        }
        return usage
    }

    static func scan(_ enumerator: FileManager.DirectoryEnumerator, into usage: inout Usage, linkedFolders: inout [URL]) {
        for case let url as URL in enumerator {
            if skippedDirectories.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    linkedFolders.append(url.resolvingSymlinksInPath())
                    continue
                }
            }
            let ext = url.pathExtension.lowercased()
            guard sourceExtensions.contains(ext), let data = FileManager.default.contents(atPath: url.path) else {
                continue
            }
            // Info.plist and Settings.bundle plists: their keys and values are the
            // keys of InfoPlist.strings and Root.strings.
            if ext == "plist" {
                guard let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
                    continue
                }
                usage.sourceFileCount += 1
                usage.literals.formUnion(plistStrings(in: object))
                continue
            }
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                continue
            }
            usage.sourceFileCount += 1
            let found = (ext == "storyboard" || ext == "xib") ? xmlStrings(in: text) : codeLiterals(in: text)
            for parts in found {
                if parts.count == 1 {
                    usage.literals.insert(parts[0])
                } else {
                    usage.interpolations.insert(parts)
                }
            }
        }
    }

    /// String literals in Swift or Objective-C source. Each literal is returned as
    /// its static parts; a literal with N interpolations has N + 1 parts.
    public static func codeLiterals(in text: String) -> [[String]] {
        let c = Array(text)
        var i = 0
        var result: [[String]] = []

        while i < c.count {
            guard c[i] == "\"" else { i += 1; continue }
            // Objective-C character literal '"' or '\"', not the start of a string.
            if i > 0, c[i - 1] == "'" || c[i - 1] == "\\", i + 1 < c.count, c[i + 1] == "'" {
                i += 2
                continue
            }

            // Multi-line literals are skipped: keys are single-line strings.
            if i + 2 < c.count, c[i + 1] == "\"", c[i + 2] == "\"" {
                i += 3
                while i + 2 < c.count, !(c[i] == "\"" && c[i + 1] == "\"" && c[i + 2] == "\"") { i += 1 }
                i += 3
                continue
            }

            i += 1
            var parts = [""]
            var closed = false
            while i < c.count, !c[i].isNewline {
                if c[i] == "\"" { closed = true; i += 1; break }
                if c[i] == "\\", i + 1 < c.count {
                    if c[i + 1] == "(" {
                        i = skipInterpolation(c, from: i + 2)
                        parts.append("")
                        continue
                    }
                    parts[parts.count - 1] += unescape(c, at: &i)
                    continue
                }
                parts[parts.count - 1].append(c[i])
                i += 1
            }
            if closed { result.append(parts) }
        }
        return result
    }

    /// Attribute values and text nodes in storyboard and xib files.
    public static func xmlStrings(in text: String) -> [[String]] {
        var result: [[String]] = []
        let c = Array(text)
        var i = 0
        var inTag = false
        while i < c.count {
            if c[i] == "<" { inTag = true; i += 1; continue }
            if c[i] == ">" {
                inTag = false
                i += 1
                let start = i
                while i < c.count, c[i] != "<" { i += 1 }
                let node = String(c[start..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !node.isEmpty { result.append([decodeEntities(node)]) }
                continue
            }
            if inTag, c[i] == "\"" {
                i += 1
                let start = i
                while i < c.count, c[i] != "\"" { i += 1 }
                result.append([decodeEntities(String(c[start..<min(i, c.count)]))])
            }
            i += 1
        }
        return result
    }

    /// Every key and string value in a property list.
    static func plistStrings(in object: Any) -> [String] {
        switch object {
        case let string as String:
            return [string]
        case let dictionary as [String: Any]:
            return Array(dictionary.keys) + dictionary.values.flatMap(plistStrings(in:))
        case let array as [Any]:
            return array.flatMap(plistStrings(in:))
        default:
            return []
        }
    }

    // MARK: - Helpers

    /// Returns the index after the `)` that closes an interpolation, skipping nested
    /// parentheses and string literals.
    static func skipInterpolation(_ c: [Character], from start: Int) -> Int {
        var i = start
        var depth = 1
        while i < c.count, depth > 0 {
            switch c[i] {
            case "(": depth += 1
            case ")": depth -= 1
            case "\"":
                i += 1
                while i < c.count, c[i] != "\"", !c[i].isNewline {
                    if c[i] == "\\" { i += 1 }
                    i += 1
                }
            default: break
            }
            i += 1
        }
        return i
    }

    /// Unescapes the sequence at `c[i]` (a backslash) and advances `i` past it.
    static func unescape(_ c: [Character], at i: inout Int) -> String {
        let next = c[i + 1]
        i += 2
        switch next {
        case "n": return "\n"
        case "t": return "\t"
        case "r": return "\r"
        case "0": return "\0"
        case "u" where i < c.count && c[i] == "{":
            var hex = ""
            var j = i + 1
            while j < c.count, c[j] != "}", hex.count < 8 { hex.append(c[j]); j += 1 }
            if let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value), j < c.count {
                i = j + 1
                return String(Character(scalar))
            }
            return "\\u"
        case "u", "U":
            // Objective-C universal character names: \u00e9 and \U0001F600.
            let width = next == "u" ? 4 : 8
            if i + width <= c.count, c[i..<i + width].allSatisfy(\.isHexDigit),
               let value = UInt32(String(c[i..<i + width]), radix: 16), let scalar = Unicode.Scalar(value) {
                i += width
                return String(Character(scalar))
            }
            return String(next)
        default: return String(next)
        }
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return s.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
