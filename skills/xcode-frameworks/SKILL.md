---
name: xcode-frameworks
description: Read and change how the targets of an Xcode project link and embed frameworks, xcframeworks, libraries and Swift package products, with the `xcode-frameworks` command - list them per target, find and remove duplicates, and set Embed & Sign, Embed Without Signing or Do Not Embed. Use when a build fails with duplicate symbols or "Multiple commands produce" for a framework, when an app crashes at launch with "Library not loaded" or "image not found", when a vendor framework has to be embedded and signed, or when a pipeline must check a project for duplicated frameworks. Use it instead of editing project.pbxproj by hand. Not for building, adding new files to a project, or CocoaPods and Swift package resolution.
---

# xcode-frameworks

`xcode-frameworks` does what the "Frameworks, Libraries, and Embedded Content" table of a target does in Xcode, from a command. It reads and writes `project.pbxproj`; it does not open Xcode.

The same project always gives the same output, and the same change always gives the same file. Use it instead of editing `project.pbxproj` yourself.

If `xcode-frameworks` is not found, install it:

```sh
brew tap ezefranca/xcode-frameworks https://github.com/ezefranca/xcode-frameworks
brew trust ezefranca/xcode-frameworks   # Homebrew asks this once for a tap that is not its own
brew install xcode-frameworks
```

## Rules

- Pass `--json` and parse it.
- The project is the `.xcodeproj`, or a folder holding exactly one; left out, it is the current folder. A `.xcworkspace` is refused: give the `.xcodeproj` that holds the targets.
- Read first: `targets`, then `list`. Take framework and target names from that output, exactly.
- Before a command that writes (`fix`, `embed`, `embed-sign`, `do-not-embed`), run it with `--dry-run` and check `changes`. Then run it without.
- A command that writes changes only `project.pbxproj`, and only when something changes. `"saved": false` with every `"changed": false` means it was already so.
- Ask the person to close the project in Xcode, or tell them Xcode will ask to reload it. Do not write while a build is running.
- After a write, show the person `git diff` of `project.pbxproj`. Do not commit for them unless asked.

## Reading

```sh
xcode-frameworks targets --json             # name, type, how many linked and embedded
xcode-frameworks list --json                # every target
xcode-frameworks list --target App --json   # one target; --target can repeat
```

Each row of `list`: `target`, `name` (file name with extension, or the package product's name), `kind` (`framework`, `xcframework`, `library`, `package`, `other`), `path` (relative to the project's folder; `SDKROOT/…` and `BUILT_PRODUCTS_DIR/…` for Xcode's own roots; empty for a package product), `linked`, and `embed`: `do-not-embed`, `embed` (without signing) or `embed-and-sign`.

A row with `"linked": false` is embedded without being linked.

## Duplicates

```sh
xcode-frameworks duplicates --json            # exit 0 either way
xcode-frameworks duplicates --strict          # exit 3 when there are any: for a pipeline
xcode-frameworks fix --dry-run --json         # what would be removed
xcode-frameworks fix                          # remove, keeping the first of each
xcode-frameworks fix --strategy keep-last
```

- A duplicate is the same file name more than once in one target's link phase, or in its embed phase. Two different paths with the same name count: that is the usual cause of duplicate symbols.
- The same framework linked by two targets (an app and its extension) is normal and is not a duplicate. `--across-targets` counts those too, and `fix --across-targets` unlinks the framework from every target but one. Use it only when the person asks for that.
- `paths` is in the order of the project. `keep-first` keeps `paths[0]`. If the wanted copy is not first or last, say so to the person instead of guessing.
- When a linked copy is removed, its embedded copy goes with it.
- `fix` removes the entries from the build phases. The files stay in the project navigator and on disk.

## Embedding

```sh
xcode-frameworks embed-sign   --frameworks Alamofire Lottie --target App --json   # Embed & Sign
xcode-frameworks embed        --frameworks Vendor.xcframework --target App        # Embed Without Signing
xcode-frameworks do-not-embed --frameworks Vendor --target App                    # stays linked
```

- A name is the whole file name, with or without its extension, in the same case. `Fire` does not match `Firebase.framework`.
- A name that is not in the project stops the command: exit 1, nothing written, the missing names in the message.
- A framework that is in more than one target needs `--target <name>` or `--all-targets`; without one the command exits 1 and lists the targets. Embed in the application target. Do not embed in a framework, an extension or a test target unless asked.
- Which to choose: a dynamic framework or xcframework that the app loads at launch needs `embed-sign`. A static one (its binary is an `ar` archive: check with `file <path>/<Name>`) needs `do-not-embed`; embedding it wastes space and can be rejected. `embed` without signing is for a framework already signed by its vendor.
- The command does not look inside the framework and does not check that the file exists.

## What it cannot do

- Add a framework that is not yet in the target, or remove one that is linked once.
- Change workspaces, CocoaPods, or which Swift packages a project uses.
- Build. Use `xcodebuild` to check that the change builds.

Exit codes: 0 done, 1 could not (no project, no such target or framework, a name in several targets), 2 wrong arguments, 3 duplicates found with `--strict`. Errors go to standard error as `error: …`; standard output stays empty on failure.
