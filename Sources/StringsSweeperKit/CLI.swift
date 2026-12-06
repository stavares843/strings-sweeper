import Foundation

public enum CLI {
    public static let usage = """
    Usage: strings-sweeper [--project PATH] [--remove] [--remove-unsure KEY ...] [--ignore PREFIX ...] [--json] <file ...>

    Lists localization keys that are not used in the project's source files.
    Files can be .strings, .stringsdict or .xcstrings.

      --project PATH    Project folder to scan (default: current directory)
      --remove          Remove unused keys (writes FILE.bak first)
      --remove-unsure KEY  With --remove, also remove this unsure key after you checked
                        it is not used (repeatable)
      --ignore PREFIX   Never report or remove keys starting with PREFIX (repeatable)
      --json            Print machine-readable JSON
      -h, --help        Show this help

    Exit status: 0 when no unused keys are left, 1 when there are, 2 on errors.
    """

    public struct Options: Equatable {
        public var project = "."
        public var remove = false
        public var ignore: [String] = []
        public var removeUnsure: [String] = []
        public var json = false
        public var help = false
        public var files: [String] = []
    }

    public struct FileReport: Codable, Equatable {
        public var path: String
        public var used: [String]
        public var unused: [String]
        public var unsure: [String]
        public var ignored: [String]
        public var removed: Bool
        public var removedUnsure: [String] = []
        public var backup: String?
    }

    struct Report: Codable {
        var project: String
        var sourceFiles: Int
        var files: [FileReport]
    }

    public static func parse(_ arguments: [String]) throws -> Options {
        var options = Options()
        var i = 0
        func value(for flag: String) throws -> String {
            i += 1
            guard i < arguments.count else { throw SweeperError.usage("\(flag) needs a value") }
            return arguments[i]
        }
        while i < arguments.count {
            let argument = arguments[i]
            switch argument {
            case "--project": options.project = try value(for: argument)
            case "--remove": options.remove = true
            case "--ignore": options.ignore.append(try value(for: argument))
            case "--remove-unsure": options.removeUnsure.append(try value(for: argument))
            case "--json": options.json = true
            case "-h", "--help": options.help = true
            default:
                if argument.hasPrefix("-") { throw SweeperError.usage("unknown option \(argument)") }
                options.files.append(argument)
            }
            i += 1
        }
        if options.files.isEmpty, !options.help {
            throw SweeperError.usage("no localization file given")
        }
        if !options.removeUnsure.isEmpty, !options.remove {
            throw SweeperError.usage("--remove-unsure needs --remove")
        }
        return options
    }

    /// Runs the tool and returns the exit status.
    public static func run(
        _ arguments: [String],
        output: (String) -> Void = { print($0) },
        errorOutput: (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
    ) -> Int32 {
        do {
            let options = try parse(arguments)
            if options.help {
                output(usage)
                return 0
            }
            return try run(options, output: output)
        } catch let error as SweeperError {
            errorOutput("error: \(error)")
            if case .usage = error { errorOutput("\n" + usage) }
            return 2
        } catch {
            errorOutput("error: \(error.localizedDescription)")
            return 2
        }
    }

    static func run(_ options: Options, output: (String) -> Void) throws -> Int32 {
        let files = try options.files.map(LocalizationFile.init(path:))
        let usage = try SourceScanner.scan(project: options.project)
        if options.remove, usage.sourceFileCount == 0 {
            throw SweeperError.usage("no source files found in \(options.project), refusing to remove anything")
        }

        // Every --remove-unsure key must be an unsure key in at least one file, so a typo
        // or a key that is actually used is never removed by this option.
        let requested = Set(options.removeUnsure)
        if !requested.isEmpty {
            var unsureAnywhere = Set<String>()
            for file in files {
                unsureAnywhere.formUnion(Sweeper.classify(keys: file.keys, usage: usage, ignoring: options.ignore).unsure)
            }
            let invalid = requested.subtracting(unsureAnywhere).sorted()
            if !invalid.isEmpty {
                throw SweeperError.usage("not an unsure key: \(invalid.joined(separator: ", "))")
            }
        }

        var reports: [FileReport] = []
        for file in files {
            let result = Sweeper.classify(keys: file.keys, usage: usage, ignoring: options.ignore)
            var report = FileReport(
                path: file.path, used: result.used, unused: result.unused,
                unsure: result.unsure, ignored: result.ignored, removed: false, backup: nil
            )
            let unsureToRemove = result.unsure.filter(requested.contains)
            if options.remove, !result.unused.isEmpty || !unsureToRemove.isEmpty {
                report.backup = try file.remove(Set(result.unused).union(unsureToRemove))
                report.removed = true
                report.removedUnsure = unsureToRemove
                report.unsure.removeAll(where: requested.contains)
            }
            reports.append(report)
        }

        let report = Report(project: options.project, sourceFiles: usage.sourceFileCount, files: reports)
        output(options.json ? json(report) : text(report))
        return reports.contains { !$0.unused.isEmpty && !$0.removed } ? 1 : 0
    }

    static func json(_ report: Report) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(report)) ?? Data(), as: UTF8.self)
    }

    static func text(_ report: Report) -> String {
        var lines = ["Scanned \(report.sourceFiles) source files in \(report.project)"]
        for file in report.files {
            let total = file.used.count + file.unused.count + file.unsure.count + file.ignored.count + file.removedUnsure.count
            lines.append("")
            lines.append("\(file.path) (\(total) keys)")
            lines.append("  used: \(file.used.count)")
            let unusedTitle = file.removed ? "unused, removed" : "unused"
            for (title, keys) in [(unusedTitle, file.unused), ("unsure, removed", file.removedUnsure), ("unsure, kept", file.unsure), ("ignored", file.ignored)]
            where !keys.isEmpty {
                lines.append("  \(title) (\(keys.count)):")
                lines += keys.map { "    \($0)" }
            }
            if let backup = file.backup {
                lines.append("  backup: \(backup)")
            }
        }
        if report.files.contains(where: { !$0.unused.isEmpty && !$0.removed }) {
            lines.append("")
            lines.append("Run again with --remove to delete the unused keys.")
        }
        return lines.joined(separator: "\n")
    }
}
