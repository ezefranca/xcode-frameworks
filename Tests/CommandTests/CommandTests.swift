import Fixtures
import XCTest

/// Runs the built command against a made-up project and checks its output, its files and its exit codes.
final class CommandTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try SampleProject.make()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private struct Result {
        let code: Int32
        let out: String
        let err: String
    }

    private func run(_ arguments: String..., in directory: URL? = nil) throws -> Result {
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("xcode-frameworks")
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = directory }
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(code: process.terminationStatus, out: String(decoding: outData, as: UTF8.self),
                      err: String(decoding: errData, as: UTF8.self))
    }

    private func json(_ text: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(text.utf8))
    }

    private var project: String { folder.appendingPathComponent("Sample.xcodeproj").path }

    func testHelpListsEveryCommandAndVersion() throws {
        let help = try run("--help")
        XCTAssertEqual(help.code, 0)
        for command in ["targets", "list", "duplicates", "fix", "embed", "embed-sign", "do-not-embed", "skill"] {
            XCTAssertTrue(help.out.contains("  \(command) "), command)
        }
        XCTAssertEqual(try run("--version").out, "0.1.0\n")
        XCTAssertTrue(try run("skill").out.hasPrefix("---\nname: xcode-frameworks\n"))
    }

    func testExitCodes() throws {
        XCTAssertEqual(try run("list", project).code, 0)
        let missing = try run("list", folder.appendingPathComponent("Missing.xcodeproj").path)
        XCTAssertEqual(missing.code, 1)
        XCTAssertTrue(missing.err.hasPrefix("error: no such file or folder"))
        XCTAssertEqual(missing.out, "")
        XCTAssertEqual(try run("list", project, "--target", "Nope").code, 1)
        XCTAssertEqual(try run("list", project, "--nonsense").code, 2)
        XCTAssertEqual(try run("embed", project).code, 2, "--frameworks is required")
        XCTAssertEqual(try run("fix", project, "--strategy", "keep-middle").code, 2)
        XCTAssertEqual(try run("nonsense").code, 2)
        XCTAssertEqual(try run("duplicates", project).code, 0)
        XCTAssertEqual(try run("duplicates", project, "--strict").code, 3)
        XCTAssertEqual(try run("duplicates", project, "--strict", "--target", "Kit").code, 0)
    }

    func testOutputHasNoColourAndIsTheSameEveryTime() throws {
        let first = try run("list", project)
        XCTAssertEqual(first.out, try run("list", project).out)
        XCTAssertFalse(first.out.contains("\u{1B}"))
        XCTAssertTrue(first.out.unicodeScalars.allSatisfy(\.isASCII))
        XCTAssertEqual(first.out.components(separatedBy: "\n").first, "TARGET  NAME               KIND         LINKED  EMBED           PATH")
        XCTAssertEqual(try run("list", project, "--json").out, try run("list", project, "--json").out)
    }

    func testProjectIsFoundFromTheCurrentFolder() throws {
        let here = try run("targets", "--json", in: folder)
        XCTAssertEqual(here.code, 0)
        let rows = try XCTUnwrap(try json(here.out) as? [[String: Any]])
        XCTAssertEqual(rows.map { $0["name"] as? String }, ["App", "Kit"])
        XCTAssertEqual(rows.first?["type"] as? String, "application")
        XCTAssertEqual(try run("targets", folder.path, "--json").out, here.out)
    }

    func testListJSON() throws {
        let rows = try XCTUnwrap(try json(try run("list", project, "--target", "App", "--json").out) as? [[String: Any]])
        XCTAssertEqual(rows.count, 7)
        let delta = try XCTUnwrap(rows.first { $0["name"] as? String == "Delta.framework" })
        XCTAssertEqual(Set(delta.keys), ["embed", "kind", "linked", "name", "path", "target"])
        XCTAssertEqual(delta["embed"] as? String, "do-not-embed")
        XCTAssertEqual(delta["path"] as? String, "Vendor/Delta.framework")
    }

    func testDryRunWritesNothing() throws {
        let before = try SampleProject.pbxproj(in: folder)
        let fix = try XCTUnwrap(try json(try run("fix", project, "--dry-run", "--json").out) as? [String: Any])
        XCTAssertEqual(fix["dryRun"] as? Bool, true)
        XCTAssertEqual(fix["saved"] as? Bool, false)
        XCTAssertEqual((fix["changes"] as? [Any])?.count, 3)
        let embed = try run("embed-sign", project, "--frameworks", "Delta", "--dry-run")
        XCTAssertTrue(embed.out.hasSuffix("Dry run: nothing written\n"))
        XCTAssertEqual(try SampleProject.pbxproj(in: folder), before)
    }

    func testFixThenNothingLeft() throws {
        let fix = try run("fix", project)
        XCTAssertEqual(fix.code, 0)
        XCTAssertTrue(fix.out.hasSuffix("Saved \(URL(fileURLWithPath: project).standardizedFileURL.path)\n"))
        XCTAssertEqual(try run("duplicates", project, "--strict").out, "No duplicates\n")
        XCTAssertEqual(try run("fix", project).out, "No duplicates\n")
    }

    func testEmbedCommands() throws {
        let sign = try XCTUnwrap(try json(try run("embed-sign", project, "--frameworks", "Delta", "Gamma", "--json").out) as? [String: Any])
        XCTAssertEqual(sign["saved"] as? Bool, true)
        let changes = try XCTUnwrap(sign["changes"] as? [[String: Any]])
        XCTAssertEqual(changes.map { $0["name"] as? String }, ["Delta.framework", "Gamma"])
        XCTAssertEqual(changes.map { $0["to"] as? String }, ["embed-and-sign", "embed-and-sign"])

        let again = try XCTUnwrap(try json(try run("embed-sign", project, "--frameworks", "Delta", "--json").out) as? [String: Any])
        XCTAssertEqual(again["saved"] as? Bool, false)

        let plain = try run("embed", "--frameworks", "Delta", in: folder)
        XCTAssertEqual(plain.out.components(separatedBy: "\n")[1], "App     Delta.framework  embed-and-sign  embed  yes")

        XCTAssertEqual(try run("do-not-embed", project, "--frameworks", "Delta.framework").code, 0)
        let rows = try XCTUnwrap(try json(try run("list", project, "--json").out) as? [[String: Any]])
        XCTAssertEqual(rows.first { $0["name"] as? String == "Delta.framework" }?["embed"] as? String, "do-not-embed")
    }

    func testEmbedRefusesWhatItCannotPlace() throws {
        let before = try SampleProject.pbxproj(in: folder)
        let unknown = try run("embed", project, "--frameworks", "Delta", "Nope")
        XCTAssertEqual(unknown.code, 1)
        XCTAssertEqual(unknown.err, "error: not found in the project: Nope; see `xcode-frameworks list`\n")
        let several = try run("embed", project, "--frameworks", "Beta")
        XCTAssertEqual(several.code, 1)
        XCTAssertTrue(several.err.contains("pass --target or --all-targets"))
        XCTAssertEqual(try SampleProject.pbxproj(in: folder), before)
        XCTAssertEqual(try run("embed", project, "--frameworks", "Beta", "--target", "Kit").code, 0)
    }
}
