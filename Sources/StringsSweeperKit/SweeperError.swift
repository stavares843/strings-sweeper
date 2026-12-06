import Foundation

public enum SweeperError: Error, CustomStringConvertible, Equatable {
    case usage(String)
    case unreadable(String)
    case unsupportedFile(String)
    case invalidFormat(path: String, reason: String)
    case validationFailed(path: String)
    case writeFailed(path: String, reason: String)

    public var description: String {
        switch self {
        case .usage(let message):
            return message
        case .unreadable(let path):
            return "cannot read \(path)"
        case .unsupportedFile(let path):
            return "unsupported file type: \(path) (expected .strings, .stringsdict or .xcstrings)"
        case .invalidFormat(let path, let reason):
            return "\(path) is not a valid localization file: \(reason)"
        case .validationFailed(let path):
            return "refusing to write \(path): the result did not parse back to the expected keys"
        case .writeFailed(let path, let reason):
            return "failed to write \(path): \(reason)"
        }
    }
}
