import Foundation
import XCTest
@testable import StringsSweeperKit

final class StringsSweeperTests: XCTestCase {
    static let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/App")

    var project: URL!

    /// Every test works on a fresh copy so nothing touches the checked-in fixture.
    override func setUpWithError() throws {
        project = FileManager.default.temporaryDirectory
            .appendingPathComponent("strings-sweeper-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: Self.fixture, to: project)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: project)
    }

    func path(_ relative: String) -> String {
        project.appendingPathComponent(relative).path
    }

    func write(_ text: String, to relative: String) throws -> String {
        let file = path(relative)
        try Data(text.utf8).write(to: URL(fileURLWithPath: file))
        return file
    }

    func run(_ arguments: [String]) -> (status: Int32, output: String) {
        var output: [String] = []
        let status = CLI.run(arguments, output: { output.append($0) }, errorOutput: { output.append($0) })
        return (status, output.joined(separator: "\n"))
    }

    func classify(_ file: String, ignoring: [String] = []) throws -> Classification {
        let keys = try LocalizationFile(path: path(file)).keys
        return Sweeper.classify(keys: keys, usage: try SourceScanner.scan(project: project.path), ignoring: ignoring)
    }

    // MARK: - .strings parsing

    func testCommentsAreNotKeys() throws {
        let keys = try LocalizationFile(path: path("en.lproj/Localizable.strings")).keys
        XCTAssertFalse(keys.contains { $0.contains("Used via") || $0.contains("line comment") })
    }

    func testMultiLineValueIsOneKey() throws {
        let keys = try LocalizationFile(path: path("en.lproj/Localizable.strings")).keys
        XCTAssertTrue(keys.contains("multi"))
        XCTAssertFalse(keys.contains { $0.contains("line two") })
    }

    func testKeysWithoutSpacesEqualSignsAndEscapes() throws {
        let keys = try LocalizationFile(path: path("en.lproj/Localizable.strings")).keys
        XCTAssertTrue(keys.contains("compact"))
        XCTAssertTrue(keys.contains("a = b"))
        XCTAssertTrue(keys.contains("esc \"q\""))
        XCTAssertEqual(keys.count, 21)
    }

    func testUTF16StringsFile() throws {
        XCTAssertEqual(try LocalizationFile(path: path("u16.strings")).keys, ["k1"])
    }

    func testBrokenStringsFileIsRejected() throws {
        let file = try write("\"multi\" = \"line one\n\"other\" = \"x\";\n", to: "Broken.strings")
        XCTAssertThrowsError(try LocalizationFile(path: file))
    }

    // MARK: - .strings removal

    func testRemovalKeepsCommentsOtherEntriesAndTrailingNewline() throws {
        let file = try LocalizationFile(path: path("en.lproj/Localizable.strings"))
        let data = try file.removing(["multi", "compact", "unused_key"])
        let text = String(decoding: data, as: UTF8.self)

        XCTAssertTrue(text.hasPrefix("/* Used via NSLocalizedString */\n"))
        XCTAssertTrue(text.contains("// line comment\n"))
        XCTAssertFalse(text.contains("line two"))
        XCTAssertFalse(text.contains("compact"))
        XCTAssertTrue(text.hasSuffix("\"derived_only\" = \"Derived\";\n"))

        let remaining = try StringsFile.propertyListKeys(data, path: "result")
        XCTAssertEqual(remaining, Set(file.keys).subtracting(["multi", "compact", "unused_key"]))
    }

    func testRemovalWithoutTrailingNewlineAndSharedLine() throws {
        let file = try write("\"a\" = \"1\"; \"b\" = \"2\";\n\"c\" = \"3\";", to: "Shared.strings")
        let data = try LocalizationFile(path: file).removing(["b"])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "\"a\" = \"1\"; \n\"c\" = \"3\";")
    }

    func testUTF16RemovalKeepsEncoding() throws {
        let file = try write("\"k1\" = \"v\";\n\"k2\" = \"w\";\n", to: "Two.strings")
        let utf16 = StringsFile.encode(try String(contentsOfFile: file), as: .utf16BigEndian)
        try utf16.write(to: URL(fileURLWithPath: file))
        let data = try LocalizationFile(path: file).removing(["k2"])
        XCTAssertEqual(Array(data.prefix(2)), [0xFE, 0xFF])
        XCTAssertEqual(try StringsFile.keys(in: data, path: file), ["k1"])
    }

    func testRemoveWritesBackup() throws {
        let file = path("en.lproj/Localizable.strings")
        let original = try Data(contentsOf: URL(fileURLWithPath: file))
        let backup = try LocalizationFile(path: file).remove(["unused_key"])
        XCTAssertEqual(backup, file + ".bak")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: backup)), original)
        XCTAssertFalse(try LocalizationFile(path: file).keys.contains("unused_key"))
    }

    // MARK: - Source scanning

    func testObjectiveCStoryboardAndXibUsagesCount() throws {
        let result = try classify("en.lproj/Localizable.strings")
        for key in ["objc_key", "sb_key", "xib_key", "ns_key", "loc_key", "text_key"] {
            XCTAssertTrue(result.used.contains(key), key)
        }
    }

    func testExactMatchNotSubstring() throws {
        // "title_long" is used; "title" is only a substring of it.
        let result = try classify("en.lproj/Localizable.strings")
        XCTAssertTrue(result.used.contains("title_long"))
        XCTAssertTrue(result.unused.contains("title"))
    }

    func testBuildAndDependencyFoldersAreSkipped() throws {
        let result = try classify("en.lproj/Localizable.strings")
        XCTAssertTrue(result.unused.contains("pods_only"))
        XCTAssertTrue(result.unused.contains("build_only"))
        XCTAssertTrue(result.unused.contains("derived_only"))
    }

    func testSymlinkedSourceFolderIsScanned() throws {
        let shared = FileManager.default.temporaryDirectory.appendingPathComponent("shared-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shared) }
        try Data("let s = NSLocalizedString(\"unused_key\", comment: \"\")\n".utf8)
            .write(to: shared.appendingPathComponent("Shared.swift"))
        try FileManager.default.createSymbolicLink(at: project.appendingPathComponent("Shared"), withDestinationURL: shared)
        // A link back into the project must not loop or count files twice.
        try FileManager.default.createSymbolicLink(at: project.appendingPathComponent("Loop"), withDestinationURL: project)

        let usage = try SourceScanner.scan(project: project.path)
        XCTAssertTrue(usage.literals.contains("unused_key"))
        XCTAssertEqual(usage.sourceFileCount, 8)
    }

    func testKeyOnlyInCommentCountsAsUsed() throws {
        // Known limitation: comments are not stripped, so this errs on the side of keeping.
        XCTAssertTrue(try classify("en.lproj/Localizable.strings").used.contains("comment_only"))
    }

    func testInfoPlistKeysCountAsUsed() throws {
        let plist: [String: Any] = ["NSCameraUsageDescription": "Camera", "CFBundleName": "App"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: path("Info.plist")))
        let strings = try write("\"NSCameraUsageDescription\" = \"Kamera\";\n\"CFBundleName\" = \"App\";\n",
                                to: "en.lproj/InfoPlist.strings")
        let result = Sweeper.classify(keys: try LocalizationFile(path: strings).keys,
                                      usage: try SourceScanner.scan(project: project.path))
        XCTAssertEqual(result.unused, [])
        XCTAssertEqual(result.used, ["CFBundleName", "NSCameraUsageDescription"])
    }

    func testCodeLiteralParts() {
        let literals = SourceScanner.codeLiterals(in: #"""
        let a = "plain \"q\""
        let b = "Hello \(user.name("x")) and \(n)!"
        NSString *s = @"objc";
        """#)
        XCTAssertEqual(literals, [["plain \"q\""], ["Hello ", " and ", "!"], ["objc"]])
    }

    func testObjectiveCCharacterLiteralsAndUniversalCharacterNames() {
        let literals = SourceScanner.codeLiterals(in: #"""
        if (c == '"') { s = NSLocalizedString(@"after_quote", nil); }
        if (c == '\"') { s = NSLocalizedString(@"after_escaped", nil); }
        t = NSLocalizedString(@"caf\u00e9 \U0001F600", nil);
        """#)
        XCTAssertEqual(literals, [["after_quote"], ["after_escaped"], ["caf\u{e9} \u{1F600}"]])
    }

    // MARK: - Interpolation

    func testInterpolatedKeysAreUnsure() throws {
        let result = try classify("en.lproj/Localizable.strings")
        XCTAssertEqual(result.unsure, ["Hello %@", "dyn_blue", "dyn_red"])
    }

    func testEscapedPercentInInterpolatedKeyIsUnsure() {
        var usage = Usage()
        usage.interpolations = [["Save 50% on ", ""]]
        usage.literals = ["100% done"]
        let result = Sweeper.classify(keys: ["Save 50%% on %@", "100%% done", "other"], usage: usage)
        XCTAssertEqual(result.unsure, ["Save 50%% on %@"])
        XCTAssertEqual(result.used, ["100%% done"])
        XCTAssertEqual(result.unused, ["other"])
    }

    func testInterpolationWithoutStaticTextIsIgnored() {
        var usage = Usage()
        usage.interpolations = [["", "_", ""]]
        XCTAssertEqual(Sweeper.classify(keys: ["a_b"], usage: usage).unused, ["a_b"])
    }

    func testUnsureKeysAreNeverRemoved() throws {
        let file = path("en.lproj/Localizable.strings")
        _ = run(["--project", project.path, "--remove", file])
        let keys = try LocalizationFile(path: file).keys
        XCTAssertTrue(keys.contains("Hello %@"))
        XCTAssertTrue(keys.contains("dyn_red"))
        XCTAssertFalse(keys.contains("unused_key"))
    }

    // MARK: - String Catalogs and stringsdict

    func testStringCatalogKeysAndRemoval() throws {
        let file = try LocalizationFile(path: path("Localizable.xcstrings"))
        XCTAssertEqual(file.keys, ["cat_unused", "cat_used"])
        XCTAssertEqual(try classify("Localizable.xcstrings").unused, ["cat_unused"])

        let text = String(decoding: try file.removing(["cat_unused"]), as: UTF8.self)
        XCTAssertTrue(text.contains("\"cat_used\" : {"))
        XCTAssertTrue(text.contains("\"sourceLanguage\" : \"en\""))
        XCTAssertFalse(text.contains("cat_unused"))
    }

    func testStringsdictKeysAndRemoval() throws {
        let file = try LocalizationFile(path: path("en.lproj/Localizable.stringsdict"))
        XCTAssertEqual(file.keys, ["items_count", "old_plural"])
        XCTAssertEqual(try classify("en.lproj/Localizable.stringsdict").unused, ["old_plural"])

        let data = try file.removing(["old_plural"])
        XCTAssertEqual(try LocalizationFile.keys(in: data, kind: .stringsdict, path: "x"), ["items_count"])
    }

    // MARK: - CLI

    func testParseOptions() throws {
        let options = try CLI.parse(["--project", "App", "--ignore", "a_", "--ignore", "b_", "--json", "x.strings"])
        XCTAssertEqual(options.project, "App")
        XCTAssertEqual(options.ignore, ["a_", "b_"])
        XCTAssertTrue(options.json)
        XCTAssertFalse(options.remove)
        XCTAssertEqual(options.files, ["x.strings"])
        XCTAssertThrowsError(try CLI.parse([]))
        XCTAssertThrowsError(try CLI.parse(["--bogus", "x.strings"]))
    }

    func testListIsSortedDryRunAndExitsOne() throws {
        let file = path("en.lproj/Localizable.strings")
        let before = try Data(contentsOf: URL(fileURLWithPath: file))
        let (status, output) = run(["--project", project.path, file])

        XCTAssertEqual(status, 1)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: file)), before)
        let unused = output.components(separatedBy: "\n")
            .drop { !$0.hasPrefix("  unused") }.dropFirst()
            .prefix { $0.hasPrefix("    ") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(unused, ["build_only", "derived_only", "pods_only", "title", "toast_actions_x", "unused_key"])
    }

    func testExitsZeroWhenNothingUnused() {
        XCTAssertEqual(run(["--project", project.path, path("u16.strings")]).status, 0)
    }

    func testRemoveThenExitsZero() {
        let file = path("en.lproj/Localizable.strings")
        XCTAssertEqual(run(["--project", project.path, "--remove", file]).status, 0)
        XCTAssertEqual(run(["--project", project.path, file]).status, 0)
    }

    func testRemoveUnsureRemovesOnlyTheGivenUnsureKey() throws {
        let file = path("en.lproj/Localizable.strings")
        let (status, output) = run(["--project", project.path, "--remove", "--remove-unsure", "dyn_red", "--json", file])
        XCTAssertEqual(status, 0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
        let report = try XCTUnwrap((json["files"] as? [[String: Any]])?.first)
        XCTAssertEqual(report["removedUnsure"] as? [String], ["dyn_red"])
        XCTAssertEqual(report["unsure"] as? [String], ["Hello %@", "dyn_blue"])

        let keys = try LocalizationFile(path: file).keys
        XCTAssertFalse(keys.contains("dyn_red"))
        XCTAssertTrue(keys.contains("dyn_blue"))
        XCTAssertTrue(keys.contains("Hello %@"))
    }

    func testRemoveUnsureRefusesKeysThatAreNotUnsure() throws {
        let file = path("en.lproj/Localizable.strings")
        let before = try Data(contentsOf: URL(fileURLWithPath: file))
        let used = try XCTUnwrap(try classify("en.lproj/Localizable.strings").used.first)
        XCTAssertEqual(run(["--project", project.path, "--remove", "--remove-unsure", used, file]).status, 2)
        XCTAssertEqual(run(["--project", project.path, "--remove", "--remove-unsure", "no_such_key", file]).status, 2)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: file)), before)
    }

    func testRemoveUnsureNeedsRemove() {
        XCTAssertThrowsError(try CLI.parse(["--remove-unsure", "dyn_red", "x.strings"]))
    }

    func testIgnorePrefix() throws {
        let result = try classify("en.lproj/Localizable.strings", ignoring: ["toast_actions"])
        XCTAssertEqual(result.ignored, ["toast_actions_x"])
        XCTAssertFalse(result.unused.contains("toast_actions_x"))
    }

    func testJSONOutput() throws {
        let (status, output) = run(["--project", project.path, "--json", path("Localizable.xcstrings")])
        XCTAssertEqual(status, 1)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
        let file = try XCTUnwrap((json["files"] as? [[String: Any]])?.first)
        XCTAssertEqual(file["unused"] as? [String], ["cat_unused"])
        XCTAssertEqual(file["used"] as? [String], ["cat_used"])
        XCTAssertEqual(json["sourceFiles"] as? Int, 7)
    }

    func testRefusesToRemoveWhenNoSourcesFound() throws {
        let empty = project.appendingPathComponent("Empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let file = path("en.lproj/Localizable.strings")
        let before = try Data(contentsOf: URL(fileURLWithPath: file))
        XCTAssertEqual(run(["--project", empty.path, "--remove", file]).status, 2)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: file)), before)
    }
}
