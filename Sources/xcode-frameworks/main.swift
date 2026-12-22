import ArgumentParser
import Foundation
import XcodeFrameworksCore

// MARK: Output

func printJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

/// A plain table: no colour, no symbols, the same bytes for the same project.
func printTable(_ header: [String], _ rows: [[String]], empty: String) {
    guard !rows.isEmpty else { print(empty); return }
    let all = [header] + rows
    let widths = header.indices.map { column in all.map { $0[column].count }.max() ?? 0 }
    for row in all {
        let cells = row.enumerated().map { index, cell in
            index == row.count - 1 ? cell : cell.padding(toLength: widths[index], withPad: " ", startingAt: 0)
        }
        print(cells.joined(separator: "  "))
    }
}

// MARK: Shared arguments

struct ProjectOptions: ParsableArguments {
    @Argument(help: "The .xcodeproj, or a folder holding exactly one. Default: the current folder.")
    var project: String?

    @Option(name: .long, help: "Only this target. Can be given more than once.")
    var target: [String] = []

    @Flag(name: .long, help: "Print JSON.")
    var json = false
}

struct WriteOptions: ParsableArguments {
    @Flag(name: .long, help: "Say what would change and write nothing.")
    var dryRun = false
}

struct WriteReport<Change: Encodable>: Encodable {
    let project: String
    let dryRun: Bool
    /// True when project.pbxproj was written.
    let saved: Bool
    let changes: [Change]
}

func finish(_ project: FrameworkProject, dryRun: Bool) throws -> Bool {
    guard project.isChanged, !dryRun else { return false }
    try project.save()
    return true
}

func printOutcome(_ project: FrameworkProject, dryRun: Bool, saved: Bool) {
    if saved {
        print("Saved \(project.path)")
    } else if dryRun, project.isChanged {
        print("Dry run: nothing written")
    } else {
        print("Nothing to change")
    }
}

// MARK: Commands

struct Targets: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "targets",
        abstract: "Targets of the project, with how many items each links and embeds."
    )

    @Argument(help: "The .xcodeproj, or a folder holding exactly one. Default: the current folder.")
    var project: String?

    @Flag(name: .long, help: "Print JSON.")
    var json = false

    func run() throws {
        let rows = try FrameworkProject(path: project).targets()
        if json { return try printJSON(rows) }
        printTable(["TARGET", "TYPE", "LINKED", "EMBEDDED"],
                   rows.map { [$0.name, $0.type, "\($0.linked)", "\($0.embedded)"] },
                   empty: "No targets")
    }
}

struct List: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "Frameworks, libraries and package products of each target, and how each is embedded."
    )

    @OptionGroup var options: ProjectOptions

    func run() throws {
        let rows = try FrameworkProject(path: options.project).frameworks(targets: options.target)
        if options.json { return try printJSON(rows) }
        printTable(["TARGET", "NAME", "KIND", "LINKED", "EMBED", "PATH"],
                   rows.map { [$0.target, $0.name, $0.kind, $0.linked ? "yes" : "no", $0.embed.rawValue, $0.path] },
                   empty: "No frameworks")
    }
}

struct Duplicates: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "duplicates",
        abstract: "Names linked or embedded more than once in a target.",
        discussion: "Exits 0 whether or not it finds any; with --strict it exits 3 when it does."
    )

    @OptionGroup var options: ProjectOptions

    @Flag(name: .long, help: "Also count a name linked by more than one target.")
    var acrossTargets = false

    @Flag(name: .long, help: "Exit 3 when there are duplicates.")
    var strict = false

    func run() throws {
        let rows = try FrameworkProject(path: options.project)
            .duplicates(targets: options.target, acrossTargets: acrossTargets)
        if options.json {
            try printJSON(rows)
        } else {
            printTable(["NAME", "PHASE", "COUNT", "TARGETS", "PATHS"],
                       rows.map { [$0.name, $0.phase, "\($0.count)", $0.targets.joined(separator: ","), $0.paths.joined(separator: ", ")] },
                       empty: "No duplicates")
        }
        if strict, !rows.isEmpty { throw ExitCode(3) }
    }
}

struct Fix: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "fix",
        abstract: "Remove duplicates, leaving one of each."
    )

    @OptionGroup var options: ProjectOptions
    @OptionGroup var write: WriteOptions

    @Flag(name: .long, help: "Also leave only one target linking each name. Unlinks it from the others.")
    var acrossTargets = false

    @Option(name: .long, help: "Which one stays: keep-first or keep-last, in the order of the project.")
    var strategy = "keep-first"

    func run() throws {
        guard let keep = Keep(rawValue: strategy) else {
            throw ValidationError("--strategy is keep-first or keep-last")
        }
        let project = try FrameworkProject(path: options.project)
        let removed = try project.removeDuplicates(keep: keep, targets: options.target, acrossTargets: acrossTargets)
        let saved = try finish(project, dryRun: write.dryRun)
        if options.json {
            return try printJSON(WriteReport(project: project.path, dryRun: write.dryRun, saved: saved, changes: removed))
        }
        printTable(["TARGET", "PHASE", "REMOVED", "PATH"],
                   removed.map { [$0.target, $0.phase, $0.name, $0.path] },
                   empty: "No duplicates")
        if !removed.isEmpty { printOutcome(project, dryRun: write.dryRun, saved: saved) }
    }
}

struct EmbedOptions: ParsableArguments {
    @OptionGroup var options: ProjectOptions
    @OptionGroup var write: WriteOptions

    @Option(name: .long, parsing: .upToNextOption,
            help: "File names as `list` prints them, with or without the extension. The whole name, not a part of it.")
    var frameworks: [String]

    @Flag(name: .long, help: "Apply in every target that has the framework.")
    var allTargets = false

    func run(_ embed: Embed) throws {
        let project = try FrameworkProject(path: options.project)
        let changes = try project.setEmbed(embed, frameworks: frameworks, targets: options.target, allTargets: allTargets)
        let saved = try finish(project, dryRun: write.dryRun)
        if options.json {
            return try printJSON(WriteReport(project: project.path, dryRun: write.dryRun, saved: saved, changes: changes))
        }
        printTable(["TARGET", "NAME", "FROM", "TO", "CHANGED"],
                   changes.map { [$0.target, $0.name, $0.from.rawValue, $0.to.rawValue, $0.changed ? "yes" : "no"] },
                   empty: "Nothing to change")
        printOutcome(project, dryRun: write.dryRun, saved: saved)
    }
}

struct EmbedCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "embed",
        abstract: "Set frameworks to Embed Without Signing."
    )
    @OptionGroup var embed: EmbedOptions
    func run() throws { try embed.run(.embed) }
}

struct EmbedSign: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "embed-sign",
        abstract: "Set frameworks to Embed & Sign."
    )
    @OptionGroup var embed: EmbedOptions
    func run() throws { try embed.run(.embedAndSign) }
}

struct DoNotEmbed: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "do-not-embed",
        abstract: "Set frameworks to Do Not Embed. They stay linked."
    )
    @OptionGroup var embed: EmbedOptions
    func run() throws { try embed.run(.none) }
}

struct Skill: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "skill",
        abstract: "Print the skill that tells an agent how to use this tool."
    )

    func run() throws {
        guard let binary = Bundle.main.executableURL?.resolvingSymlinksInPath() else {
            throw Failure("cannot tell where this command is installed")
        }
        let folder = binary.deletingLastPathComponent()
        let places = [
            "../share/xcode-frameworks/skills/xcode-frameworks/SKILL.md",  // Homebrew, make install
            "../../skills/xcode-frameworks/SKILL.md",                      // .build/release
            "../../../skills/xcode-frameworks/SKILL.md",                   // .build/<arch>/release
        ]
        for place in places {
            let url = folder.appendingPathComponent(place).standardizedFileURL
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                print(text, terminator: text.hasSuffix("\n") ? "" : "\n")
                return
            }
        }
        throw Failure("SKILL.md is not installed next to this command; it is in the repository under skills/xcode-frameworks")
    }
}

struct XcodeFrameworks: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "xcode-frameworks",
        abstract: "Read and set how an Xcode project links and embeds its frameworks.",
        discussion: """
            Does what the "Frameworks, Libraries, and Embedded Content" table of a target does, from a command.
            Every command takes --json. The commands that write take --dry-run.
            Exit codes: 0 done, 1 could not, 2 wrong arguments, 3 duplicates found with --strict.
            """,
        version: XcodeFrameworksVersion.number,
        subcommands: [Targets.self, List.self, Duplicates.self, Fix.self,
                      EmbedCommand.self, EmbedSign.self, DoNotEmbed.self, Skill.self]
    )
}

// MARK: Start

func fail(_ message: String, code: Int32) -> Never {
    if !message.isEmpty { FileHandle.standardError.write(Data((message + "\n").utf8)) }
    exit(code)
}

do {
    var command = try XcodeFrameworks.parseAsRoot()
    try command.run()
} catch let failure as Failure {
    fail("error: \(failure.description)", code: 1)
} catch {
    let code = XcodeFrameworks.exitCode(for: error)
    let message = XcodeFrameworks.fullMessage(for: error)
    if code == .success {
        print(message)
        exit(0)
    }
    fail(message, code: code == .validationFailure ? 2 : code.rawValue)
}
