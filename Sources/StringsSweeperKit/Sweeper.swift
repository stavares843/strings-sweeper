import Foundation

public struct Classification: Equatable {
    public var used: [String] = []
    public var unused: [String] = []
    /// Not found as a plain literal, but an interpolated literal could produce it
    /// (`"Hello \(name)"` for `"Hello %@"`, `"color_\(c)"` for `"color_red"`).
    /// Never removed.
    public var unsure: [String] = []
    /// Matched an `--ignore` prefix. Never removed.
    public var ignored: [String] = []
}

public enum Sweeper {
    public static func classify(keys: [String], usage: Usage, ignoring prefixes: [String] = []) -> Classification {
        let patterns = usage.interpolations.compactMap(pattern(for:))
        var result = Classification()
        for key in keys.sorted() {
            // SwiftUI and String(localized:) escape a literal "%" as "%%" in the key,
            // so `Text("50% off \(x)")` looks up "50%% off %@".
            let variants = key.contains("%%") ? [key, key.replacingOccurrences(of: "%%", with: "%")] : [key]
            if prefixes.contains(where: key.hasPrefix) {
                result.ignored.append(key)
            } else if variants.contains { usage.literals.contains($0) } {
                result.used.append(key)
            } else if patterns.contains(where: { pattern in variants.contains(where: pattern.matches) }) {
                result.unsure.append(key)
            } else {
                result.unused.append(key)
            }
        }
        return result
    }

    struct Pattern {
        let prefix: String
        let suffix: String
        let regex: NSRegularExpression

        func matches(_ key: String) -> Bool {
            guard key.hasPrefix(prefix), key.hasSuffix(suffix) else { return false }
            let range = NSRange(key.startIndex..., in: key)
            return regex.firstMatch(in: key, range: range) != nil
        }
    }

    /// Turns the static parts of an interpolated literal into `^part.*part$`.
    /// Literals with almost no static text (`"\(a)_\(b)"`) would match nearly
    /// every key, so they are skipped.
    static func pattern(for parts: [String]) -> Pattern? {
        let staticText = parts.joined().filter { !$0.isWhitespace }
        guard staticText.count >= 2, let first = parts.first, let last = parts.last else { return nil }
        let body = parts.map(NSRegularExpression.escapedPattern(for:)).joined(separator: ".*")
        guard let regex = try? NSRegularExpression(pattern: "^\(body)$", options: [.dotMatchesLineSeparators]) else {
            return nil
        }
        return Pattern(prefix: first, suffix: last, regex: regex)
    }
}
