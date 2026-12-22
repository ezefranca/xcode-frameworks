import Fixtures
import XCTest
@testable import XcodeFrameworksCore

final class XcodeFrameworksCoreTests: XCTestCase {
    private var folder: URL!
    private var projectPath: String { folder.appendingPathComponent("Sample.xcodeproj").path }

    override func setUpWithError() throws {
        folder = try SampleProject.make()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func open() throws -> FrameworkProject { try FrameworkProject(path: projectPath) }

    private func embed(_ name: String, path: String? = nil, target: String = "App") throws -> Embed? {
        try open().frameworks(targets: [target]).first { $0.name == name && (path == nil || $0.path == path) }?.embed
    }

    // MARK: Finding the project

    func testLocatesTheProjectFromItsFolder() throws {
        XCTAssertEqual(try FrameworkProject.locate(folder.path), URL(fileURLWithPath: projectPath).standardizedFileURL.path)
        XCTAssertEqual(try FrameworkProject.locate(projectPath), URL(fileURLWithPath: projectPath).standardizedFileURL.path)
    }

    func testLocateFailsWithoutExactlyOneProject() throws {
        let empty = folder.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertThrowsError(try FrameworkProject.locate(empty.path)) { XCTAssertTrue("\($0)".contains("no .xcodeproj")) }

        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Second.xcodeproj"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try FrameworkProject.locate(folder.path)) { XCTAssertTrue("\($0)".contains("more than one")) }

        XCTAssertThrowsError(try FrameworkProject.locate(folder.appendingPathComponent("missing").path))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("A.xcworkspace"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try FrameworkProject.locate(folder.appendingPathComponent("A.xcworkspace").path)) {
            XCTAssertTrue("\($0)".contains("workspace"))
        }
    }

    // MARK: Reading

    func testTargets() throws {
        XCTAssertEqual(try open().targets(), [
            TargetInfo(name: "App", type: "application", linked: 7, embedded: 3),
            TargetInfo(name: "Kit", type: "framework", linked: 1, embedded: 0),
        ])
    }

    func testListIsSortedAndComplete() throws {
        let rows = try open().frameworks()
        XCTAssertEqual(rows.map { "\($0.target) \($0.name) \($0.kind) \($0.embed.rawValue) \($0.path)" }, [
            "App Alpha.xcframework xcframework embed-and-sign Other/Alpha.xcframework",
            "App Alpha.xcframework xcframework embed-and-sign Vendor/Alpha.xcframework",
            "App Beta.framework framework embed Vendor/Beta.framework",
            "App Beta.framework framework embed Vendor/Beta.framework",
            "App Delta.framework framework do-not-embed Vendor/Delta.framework",
            "App Gamma package do-not-embed ",
            "App libz.tbd library do-not-embed SDKROOT/usr/lib/libz.tbd",
            "Kit Beta.framework framework do-not-embed Vendor/Beta.framework",
        ])
        XCTAssertTrue(rows.allSatisfy(\.linked))
    }

    func testListOfOneTargetAndUnknownTarget() throws {
        XCTAssertEqual(try open().frameworks(targets: ["Kit"]).map(\.name), ["Beta.framework"])
        XCTAssertThrowsError(try open().frameworks(targets: ["Nope"])) {
            XCTAssertEqual("\($0)", "no target named Nope; targets: App, Kit")
        }
    }

    func testReadingTwiceGivesTheSameAnswer() throws {
        XCTAssertEqual(try open().frameworks(), try open().frameworks())
        XCTAssertEqual(try open().duplicates(acrossTargets: true), try open().duplicates(acrossTargets: true))
    }

    // MARK: Duplicates

    func testDuplicatesWithinATarget() throws {
        XCTAssertEqual(try open().duplicates(), [
            Duplicate(name: "Alpha.xcframework", phase: "embed", targets: ["App"], count: 2,
                      paths: ["Vendor/Alpha.xcframework", "Other/Alpha.xcframework"]),
            Duplicate(name: "Alpha.xcframework", phase: "link", targets: ["App"], count: 2,
                      paths: ["Vendor/Alpha.xcframework", "Other/Alpha.xcframework"]),
            Duplicate(name: "Beta.framework", phase: "link", targets: ["App"], count: 2,
                      paths: ["Vendor/Beta.framework", "Vendor/Beta.framework"]),
        ])
        XCTAssertEqual(try open().duplicates(targets: ["Kit"]), [])
    }

    func testDuplicatesAcrossTargets() throws {
        let beta = try open().duplicates(acrossTargets: true).first { $0.name == "Beta.framework" }
        XCTAssertEqual(beta?.count, 3)
        XCTAssertEqual(beta?.targets, ["App", "Kit"])
    }

    func testFixKeepsTheFirstAndItsEmbeddedCopy() throws {
        let project = try open()
        let removed = try project.removeDuplicates()
        XCTAssertEqual(removed.map { "\($0.target) \($0.phase) \($0.path)" }, [
            "App embed Other/Alpha.xcframework",
            "App link Other/Alpha.xcframework",
            "App link Vendor/Beta.framework",
        ])
        XCTAssertTrue(project.isChanged)
        try project.save()

        let after = try open()
        XCTAssertEqual(try after.duplicates(), [])
        XCTAssertEqual(try after.frameworks(targets: ["App"]).map(\.path), [
            "Vendor/Alpha.xcframework", "Vendor/Beta.framework", "Vendor/Delta.framework", "", "SDKROOT/usr/lib/libz.tbd",
        ])
        XCTAssertEqual(try embed("Alpha.xcframework"), .embedAndSign)
        XCTAssertEqual(try embed("Beta.framework"), .embed)
        XCTAssertEqual(try open().frameworks(targets: ["Kit"]).count, 1, "another target is left alone")
        // Fixing again finds nothing and changes nothing.
        XCTAssertEqual(try after.removeDuplicates(), [])
        XCTAssertFalse(after.isChanged)
    }

    func testFixKeepLastKeepsTheEmbeddedCopyOfTheLinkedFile() throws {
        let project = try open()
        _ = try project.removeDuplicates(keep: .last)
        try project.save()
        let alpha = try open().frameworks(targets: ["App"]).filter { $0.name == "Alpha.xcframework" }
        XCTAssertEqual(alpha.map(\.path), ["Other/Alpha.xcframework"])
        XCTAssertEqual(alpha.map(\.embed), [.embedAndSign])
        XCTAssertEqual(alpha.map(\.linked), [true])
    }

    func testFixAcrossTargetsUnlinksFromTheOthers() throws {
        let project = try open()
        _ = try project.removeDuplicates(acrossTargets: true)
        try project.save()
        XCTAssertEqual(try open().frameworks(targets: ["Kit"]), [])
        XCTAssertEqual(try open().duplicates(acrossTargets: true), [])
    }

    func testFixLeavesNoOrphanBuildFiles() throws {
        let before = try SampleProject.pbxproj(in: folder).components(separatedBy: "isa = PBXBuildFile").count - 1
        let project = try open()
        let removed = try project.removeDuplicates()
        try project.save()
        let after = try SampleProject.pbxproj(in: folder).components(separatedBy: "isa = PBXBuildFile").count - 1
        XCTAssertEqual(before - after, removed.count)
    }

    // MARK: Embedding

    func testEmbedAndSign() throws {
        let project = try open()
        let changes = try project.setEmbed(.embedAndSign, frameworks: ["Delta"])
        XCTAssertEqual(changes, [EmbedChange(target: "App", name: "Delta.framework", path: "Vendor/Delta.framework",
                                             from: .none, to: .embedAndSign, changed: true)])
        try project.save()
        XCTAssertEqual(try embed("Delta.framework"), .embedAndSign)
        XCTAssertTrue(try SampleProject.pbxproj(in: folder).contains("Delta.framework in Embed Frameworks */ = {isa = PBXBuildFile; fileRef"))
    }

    func testEmbedIsIdempotent() throws {
        let first = try open()
        _ = try first.setEmbed(.embedAndSign, frameworks: ["Delta.framework"])
        try first.save()
        let saved = try SampleProject.pbxproj(in: folder)

        let second = try open()
        let changes = try second.setEmbed(.embedAndSign, frameworks: ["Delta.framework"])
        XCTAssertEqual(changes.map(\.changed), [false])
        XCTAssertFalse(second.isChanged)
        try second.save()
        XCTAssertEqual(try SampleProject.pbxproj(in: folder), saved, "writing an unchanged project gives the same bytes")
    }

    func testSwitchingBetweenTheThreeStates() throws {
        var project = try open()
        // Beta is linked twice by App but is one file: one change.
        let toSign = try project.setEmbed(.embedAndSign, frameworks: ["Beta"], targets: ["App"])
        XCTAssertEqual(toSign.map(\.from), [.embed])
        try project.save()
        XCTAssertEqual(try embed("Beta.framework"), .embedAndSign)

        project = try open()
        _ = try project.setEmbed(.embed, frameworks: ["Beta"], targets: ["App"])
        try project.save()
        XCTAssertEqual(try embed("Beta.framework"), .embed)

        project = try open()
        _ = try project.setEmbed(.none, frameworks: ["Beta"], targets: ["App"])
        try project.save()
        XCTAssertEqual(try embed("Beta.framework"), Embed.none)
        XCTAssertEqual(try open().frameworks(targets: ["App"]).filter { $0.name == "Beta.framework" }.count, 2, "still linked")
    }

    func testEmbedCreatesThePhaseWhenATargetHasNone() throws {
        let project = try open()
        _ = try project.setEmbed(.embed, frameworks: ["Beta"], targets: ["Kit"])
        try project.save()
        XCTAssertEqual(try embed("Beta.framework", target: "Kit"), .embed)
        XCTAssertEqual(try open().targets().first { $0.name == "Kit" }?.embedded, 1)
    }

    func testNewPhaseFollowsTheProjectsWayOfNamingTheFolder() throws {
        let named = try SampleProject.make(namedEmbedFolder: true)
        defer { try? FileManager.default.removeItem(at: named) }
        let project = try FrameworkProject(path: named.path)
        XCTAssertEqual(try project.frameworks(targets: ["App"]).first { $0.name == "Beta.framework" }?.embed, .embed)
        _ = try project.setEmbed(.embedAndSign, frameworks: ["Beta"], targets: ["Kit"])
        try project.save()
        let text = try SampleProject.pbxproj(in: named)
        XCTAssertEqual(text.components(separatedBy: "dstSubfolder = Frameworks;").count - 1, 2)
        XCTAssertFalse(text.contains("dstSubfolderSpec"))
    }

    func testPackageProductCanBeEmbedded() throws {
        let project = try open()
        _ = try project.setEmbed(.embedAndSign, frameworks: ["Gamma"])
        try project.save()
        XCTAssertEqual(try embed("Gamma"), .embedAndSign)
    }

    func testANameInSeveralTargetsNeedsAChoice() throws {
        let project = try open()
        XCTAssertThrowsError(try project.setEmbed(.embed, frameworks: ["Beta"])) {
            XCTAssertEqual("\($0)", "Beta is in 2 targets (App, Kit); pass --target or --all-targets")
        }
        XCTAssertFalse(project.isChanged)
        XCTAssertEqual(try project.setEmbed(.embedAndSign, frameworks: ["Beta"], allTargets: true).map(\.target), ["App", "Kit"])
    }

    func testNamesMatchWholeNotPart() throws {
        let project = try open()
        XCTAssertThrowsError(try project.setEmbed(.embed, frameworks: ["Delta", "Del", "delta"])) {
            XCTAssertEqual("\($0)", "not found in the project: Del, delta; see `xcode-frameworks list`")
        }
        XCTAssertFalse(project.isChanged, "one missing name stops the whole change")
    }

    // MARK: The same bytes

    func testTheSameChangeGivesTheSameFile() throws {
        let other = try SampleProject.make()
        defer { try? FileManager.default.removeItem(at: other) }
        XCTAssertEqual(try SampleProject.pbxproj(in: folder), try SampleProject.pbxproj(in: other))
        for place in [folder!, other] {
            let project = try FrameworkProject(path: place.path)
            _ = try project.removeDuplicates()
            _ = try project.setEmbed(.embedAndSign, frameworks: ["Delta", "Gamma"])
            _ = try project.setEmbed(.embed, frameworks: ["Beta"], targets: ["Kit"])
            try project.save()
        }
        XCTAssertEqual(try SampleProject.pbxproj(in: folder), try SampleProject.pbxproj(in: other))
    }

    func testTheExampleInTheRepositoryIsTheSampleProject() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        XCTAssertEqual(try SampleProject.pbxproj(in: root.appendingPathComponent("Examples")), try SampleProject.pbxproj(in: folder))
    }

    // MARK: Version

    func testVersionIsTheSameEverywhere() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func read(_ name: String) throws -> String { try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8) }
        let version = XcodeFrameworksVersion.number
        XCTAssertEqual(try read("VERSION").trimmingCharacters(in: .whitespacesAndNewlines), version)
        XCTAssertTrue(try read("Formula/xcode-frameworks.rb").contains("tag: \"\(version)\""))
        let firstEntry = try read("CHANGELOG.md").components(separatedBy: "\n").first { $0.hasPrefix("## ") }
        XCTAssertEqual(firstEntry?.hasPrefix("## \(version) "), true)
    }
}
