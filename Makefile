PREFIX ?= /usr/local
SKILLS ?= $(HOME)/.claude/skills

.PHONY: build test install install-skill demo

build:
	swift build -c release

test:
	swift test

# Without Homebrew: make install, or make install PREFIX=$$HOME/.local
install: build
	install -d "$(PREFIX)/bin" "$(PREFIX)/share/xcode-frameworks/skills/xcode-frameworks"
	install "$$(swift build -c release --show-bin-path)/xcode-frameworks" "$(PREFIX)/bin/xcode-frameworks"
	install -m 644 skills/xcode-frameworks/SKILL.md "$(PREFIX)/share/xcode-frameworks/skills/xcode-frameworks/SKILL.md"

# Gives Claude Code the skill, for every project of this user.
install-skill:
	install -d "$(SKILLS)/xcode-frameworks"
	install -m 644 skills/xcode-frameworks/SKILL.md "$(SKILLS)/xcode-frameworks/SKILL.md"

# Draws assets/demo.gif again from what the command prints for Examples/Sample.xcodeproj.
demo: build
	swift assets/demo.swift "$$(swift build -c release --show-bin-path)" Examples assets/demo.gif
