import Foundation

/// A `.strings`, `.stringsdict` or `.xcstrings` file and the keys it defines.
public struct LocalizationFile {
    public enum Kind: String {
        case strings, stringsdict, xcstrings
    }

    public let path: String
    public let kind: Kind
    /// Sorted keys defined in the file.
    public let keys: [String]
    let data: Data

    public init(path: String) throws {
        guard let kind = Kind(rawValue: URL(fileURLWithPath: path).pathExtension.lowercased()) else {
            throw SweeperError.unsupportedFile(path)
        }
        guard let data = FileManager.default.contents(atPath: path) else {
            throw SweeperError.unreadable(path)
        }
        self.path = path
        self.kind = kind
        self.data = data
        self.keys = try Self.keys(in: data, kind: kind, path: path).sorted()
    }

    /// Returns the file contents without `keysToRemove`. Throws instead of returning
    /// anything that does not parse back to exactly the remaining keys.
    public func removing(_ keysToRemove: Set<String>) throws -> Data {
        let result: Data
        switch kind {
        case .strings:
            result = try StringsFile.removing(keysToRemove, from: data, path: path)
        case .stringsdict:
            result = try Self.removingFromStringsdict(keysToRemove, data: data, path: path)
        case .xcstrings:
            result = try Self.removingFromCatalog(keysToRemove, data: data, path: path)
        }

        let expected = Set(keys).subtracting(keysToRemove)
        guard let remaining = try? Self.keys(in: result, kind: kind, path: path), Set(remaining) == expected else {
            throw SweeperError.validationFailed(path: path)
        }
        return result
    }

    /// Writes `path.bak`, then the file without `keysToRemove`. Returns the backup path.
    @discardableResult
    public func remove(_ keysToRemove: Set<String>) throws -> String {
        let newData = try removing(keysToRemove)
        let backup = path + ".bak"
        do {
            try data.write(to: URL(fileURLWithPath: backup))
            try newData.write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch {
            throw SweeperError.writeFailed(path: path, reason: error.localizedDescription)
        }
        return backup
    }

    // MARK: - Formats

    static func keys(in data: Data, kind: Kind, path: String) throws -> [String] {
        switch kind {
        case .strings:
            return try StringsFile.keys(in: data, path: path)
        case .stringsdict:
            return Array(try stringsdict(data, path: path).keys)
        case .xcstrings:
            return Array(try catalog(data, path: path).strings.keys)
        }
    }

    static func stringsdict(_ data: Data, path: String) throws -> [String: Any] {
        guard let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = object as? [String: Any] else {
            throw SweeperError.invalidFormat(path: path, reason: "not a property list dictionary")
        }
        return dictionary
    }

    static func removingFromStringsdict(_ keys: Set<String>, data: Data, path: String) throws -> Data {
        let dictionary = try stringsdict(data, path: path).filter { !keys.contains($0.key) }
        return try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
    }

    static func catalog(_ data: Data, path: String) throws -> (root: [String: Any], strings: [String: Any]) {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any],
              let strings = root["strings"] as? [String: Any] else {
            throw SweeperError.invalidFormat(path: path, reason: "not a String Catalog (no \"strings\" object)")
        }
        return (root, strings)
    }

    static func removingFromCatalog(_ keys: Set<String>, data: Data, path: String) throws -> Data {
        var (root, strings) = try catalog(data, path: path)
        for key in keys { strings.removeValue(forKey: key) }
        root["strings"] = strings
        // Pretty printed with sorted keys and " : " separators, like Xcode writes it.
        var result = try JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        if data.last == UInt8(ascii: "\n"), result.last != UInt8(ascii: "\n") {
            result.append(UInt8(ascii: "\n"))
        }
        return result
    }
}
