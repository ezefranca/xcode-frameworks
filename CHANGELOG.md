# Changelog

## 0.1.0 — 2026-12-22

Rewritten for agents and pipelines: the same project gives the same output, byte for byte.

- Every command takes `--json`. Output has no colour and no symbols and is sorted.
- Exit codes mean something: 0 done, 1 could not, 2 wrong arguments, 3 duplicates found with `--strict`.
- `fix`, `embed`, `embed-sign` and `do-not-embed` take `--dry-run`, write only when something changes, and write only `project.pbxproj`.
- New: `targets`, `do-not-embed`, `skill`, `--target`, `--all-targets`, `--version`. The project argument can be a folder, or left out for the current folder.
- Swift package products are listed and can be embedded.
- A skill for Claude Code in `skills/xcode-frameworks`; `xcode-frameworks skill` prints it.
- Installs with Homebrew (the repository is its own tap) or `make install`; `XcodeFrameworksCore` is a library product.

Changed from 0.0.1:

- `duplicates` and `fix` look inside each target. A framework linked by two targets is no longer a duplicate, and `fix` no longer unlinks it from one of them, unless you pass `--across-targets`.
- `duplicates` prints only duplicates; its `--duplicates` flag is gone.
- `--frameworks` matches the whole file name, with or without its extension, and no longer any name that contains the text.
- `embed` sets Embed Without Signing. Before, it marked the linked file as signed.
- A framework in several targets needs `--target` or `--all-targets`.
- A name that is not in the project stops the command with exit 1 and nothing written.
- `fix` also removes the build file it unlinks, where 0.0.1 left it behind in the project file.
- `--verbose` is gone.
- Needs macOS 14.
