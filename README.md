<p align="center">
  <img src="assets/logo.svg" width="96" height="96" alt="xcode-frameworks logo">
</p>

<h1 align="center">xcode-frameworks</h1>

<p align="center">
  Lets agents and pipelines read and set how an Xcode project links and embeds its frameworks.
</p>

<p align="center">
  <a href="https://github.com/ezefranca/xcode-frameworks/actions/workflows/ci.yml"><img src="https://github.com/ezefranca/xcode-frameworks/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI status"></a>
  <a href="https://github.com/ezefranca/xcode-frameworks/tags"><img src="https://img.shields.io/github/v/tag/ezefranca/xcode-frameworks?label=version" alt="Latest version"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-blue" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-5.10%2B-orange" alt="Swift 5.10 or later">
  <img src="https://img.shields.io/badge/install-Homebrew-yellow" alt="Installs with Homebrew">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
</p>

---

<p align="center">
  <img src="assets/demo.gif" width="753" alt="xcode-frameworks listing the frameworks of a project, finding duplicates, fixing them, and setting one to Embed &amp; Sign">
</p>

## What it is, and what it is not

`xcode-frameworks` does what the **Frameworks, Libraries, and Embedded Content** table of a target does in Xcode, from a command: it lists what each target links, finds the same framework added twice, and sets a framework to Embed & Sign, Embed Without Signing or Do Not Embed.

It exists because projects that add vendor frameworks by hand end up with the same dependency twice (duplicate symbols at build time) or a framework that is not embedded (a crash at launch), and fixing either meant opening Xcode and clicking.

> [!IMPORTANT]
> **It is not a replacement for `xcodebuild`**, and not a project generator. It does not build, and it does not add new files or packages to a project. It changes two things in `project.pbxproj`: which frameworks a target links more than once, and how each is embedded.

- **Deterministic.** The same project gives the same output, byte for byte: sorted, no colour, no symbols. The same change gives the same file.
- **Made for agents.** Every command takes `--json`, and exit codes say what happened.
- **Safe to try.** The commands that write take `--dry-run`, write only when something changes, and touch only `project.pbxproj`.
- **Exact.** Names match whole, not in part. A name that is not in the project, or is in several targets, stops the command before anything is written.

## Install

**Homebrew** (this repository is its own tap):

```sh
brew tap ezefranca/xcode-frameworks https://github.com/ezefranca/xcode-frameworks
brew trust ezefranca/xcode-frameworks   # Homebrew asks this once for a tap that is not its own
brew install xcode-frameworks
```

**From source:**

```sh
make install                      # to /usr/local/bin
make install PREFIX=$HOME/.local  # somewhere else
```

**As a Swift package**, to do the same from your own code:

```swift
.package(url: "https://github.com/ezefranca/xcode-frameworks.git", from: "0.1.0")
// then depend on the product "XcodeFrameworksCore"
```

Needs macOS 14 or later and Xcode 16 or later to build.

## For agents

`skills/xcode-frameworks/SKILL.md` is a skill for Claude Code: when to use the tool, which command answers which question, how to choose between the three embed settings, and what it cannot do.

```sh
make install-skill          # copies it to ~/.claude/skills/xcode-frameworks
xcode-frameworks skill      # prints it, from a Homebrew install too
```

| Exit code | Meaning |
|---|---|
| 0 | Done |
| 1 | Could not: no project, no such target or framework, a name in several targets |
| 2 | Wrong arguments |
| 3 | Duplicates found, with `duplicates --strict` |

Errors go to standard error as `error: …`. Standard output stays empty on failure.

## Commands

`[project]` is the `.xcodeproj`, or a folder holding exactly one. Left out, it is the current folder. Every command takes `--json`, and all but `targets` take `--target <name>`, which can be given more than once.

| Command | What it does | In Xcode |
|---|---|---|
| `targets [project]` | Targets, with how many items each links and embeds | The target list |
| `list [project]` | Frameworks, libraries and package products of each target, and how each is embedded | General → Frameworks, Libraries, and Embedded Content |
| `duplicates [project]` | Names linked or embedded more than once in a target | Reading that table for each target |
| `fix [project]` | Removes duplicates, leaving one of each | Selecting the extra rows and pressing − |
| `embed-sign [project] --frameworks <name…>` | Sets Embed & Sign | The Embed pop-up |
| `embed [project] --frameworks <name…>` | Sets Embed Without Signing | The Embed pop-up |
| `do-not-embed [project] --frameworks <name…>` | Sets Do Not Embed; the framework stays linked | The Embed pop-up |
| `skill` | Prints the agent skill | |

Options:

- `--dry-run` on `fix` and the three embed commands: says what would change and writes nothing.
- `duplicates --strict` exits 3 when there are duplicates, for a pipeline step.
- `--across-targets` on `duplicates` and `fix` also counts a name linked by more than one target. `fix --across-targets` unlinks it from every target but one.
- `fix --strategy keep-first` (the default) or `keep-last`, in the order of the project.
- `--all-targets` on the embed commands applies to every target that has the framework. Without it or `--target`, a framework that is in several targets is refused.
- A framework name is its file name, with or without the extension: `Alamofire` or `Alamofire.xcframework`.

### In a pipeline

```sh
# Fail the build when a framework was added twice.
xcode-frameworks duplicates MyApp.xcodeproj --strict
```

### JSON

```console
$ xcode-frameworks list Examples --target Kit --json
[
  {
    "embed" : "do-not-embed",
    "kind" : "framework",
    "linked" : true,
    "name" : "Beta.framework",
    "path" : "Vendor/Beta.framework",
    "target" : "Kit"
  }
]
```

`Examples/Sample.xcodeproj` is a made-up project with duplicates in it, to try the commands on.

## How it works

- The project file is read and written with [XcodeProj](https://github.com/tuist/XcodeProj). On projects made by Xcode, a change adds or removes only the lines of that change.
- **Linked** is the target's Frameworks build phase. **Embedded** is its Copy Files phase whose destination is Frameworks, whatever its name; `CodeSignOnCopy` on the entry means signed.
- **A duplicate** is the same file name more than once in one of those phases of one target. Two paths with the same name count.
- When `fix` removes a linked copy, the embedded copy of that file goes with it, and the build file is removed from the project, not just from the phase.
- Paths are shown relative to the project's folder, so output does not depend on where the project is checked out.

## Limits

- It does not add a framework to a target, and does not remove one that is linked once.
- It does not look inside a framework: it cannot tell a static framework from a dynamic one, and does not check that the file exists.
- `fix` takes entries out of the build phases. The file stays in the project navigator and on disk.
- Setting a framework to Do Not Embed leaves an empty Embed Frameworks phase behind, as Xcode does.
- Workspaces, CocoaPods and Swift package resolution are not touched. Give the `.xcodeproj`, not the `.xcworkspace`.
- Xcode asks to reload a project that changes while it is open.

## Development

```sh
swift build
swift test
make demo      # draws assets/demo.gif again from the command's real output
```

- `Sources/XcodeFrameworksCore` reads and changes the project; `Sources/xcode-frameworks/main.swift` is the command.
- `Tests/Fixtures` builds a made-up project. `Tests/XcodeFrameworksCoreTests` checks reading, duplicates, the three embed settings and that the same change gives the same bytes. `Tests/CommandTests` runs the built command and checks arguments, output, exit codes and that `--dry-run` writes nothing. Both run in GitHub Actions on every push.
- The version lives in `VERSION`, `XcodeFrameworksVersion.number`, the formula's tag and the top entry of `CHANGELOG.md`; a test fails if they disagree.

## The family

Tools of the same shape, one for each thing Xcode keeps behind its windows: a native binary, `--json` on every command, and a skill for agents.

- [xcode-permissions](https://github.com/ezefranca/xcode-permissions) reads, checks and sets the permissions an Xcode project declares.
- [xcode-tools](https://github.com/ezefranca/xcode-tools) reaches what Xcode shows only in its windows.
- [xcode-instruments](https://github.com/ezefranca/xcode-instruments) records Instruments traces and reads them as numbers.
- [xcode-tests](https://github.com/ezefranca/xcode-tests) says which tests run, turns code coverage on and off, and reads what a run measured.
- [xcode-assets](https://github.com/ezefranca/xcode-assets) finds the assets of an Xcode project that nothing uses, and eight other asset problems.

## License

MIT. See [LICENSE](LICENSE).
