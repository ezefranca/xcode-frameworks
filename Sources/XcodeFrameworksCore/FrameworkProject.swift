import Foundation
import PathKit
import XcodeProj

/// Something the tool could not do. The command prints it and exits 1.
public struct Failure: Error, CustomStringConvertible, Equatable {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// How a target carries a framework into its product.
public enum Embed: String, Codable, CaseIterable, Sendable {
    case none = "do-not-embed"
    case embed = "embed"
    case embedAndSign = "embed-and-sign"
}

/// One framework, library or package product of one target.
public struct LinkedFramework: Codable, Equatable, Sendable {
    public let target: String
    /// File name with its extension, or the package product's name.
    public let name: String
    /// framework, xcframework, library, package or other.
    public let kind: String
    /// Relative to the folder of the project where Xcode says so; empty for a package product.
    public let path: String
    public let linked: Bool
    public let embed: Embed
}

public struct TargetInfo: Codable, Equatable, Sendable {
    public let name: String
    /// Xcode's product type without its prefix: application, framework, app-extension…
    public let type: String
    public let linked: Int
    public let embedded: Int
}

/// The same name more than once where one is expected.
public struct Duplicate: Codable, Equatable, Sendable {
    public let name: String
    /// link or embed.
    public let phase: String
    public let targets: [String]
    public let count: Int
    public let paths: [String]
}

public struct Removal: Codable, Equatable, Sendable {
    public let target: String
    public let name: String
    public let phase: String
    public let path: String
}

public struct EmbedChange: Codable, Equatable, Sendable {
    public let target: String
    public let name: String
    public let path: String
    public let from: Embed
    public let to: Embed
    public let changed: Bool
}

public enum Keep: String, CaseIterable, Sendable {
    case first = "keep-first"
    case last = "keep-last"
}

/// An Xcode project, read for its frameworks. Nothing is written until `save()`.
public final class FrameworkProject {
    /// The .xcodeproj, as an absolute path.
    public let path: String
    /// True once something was changed in memory.
    public private(set) var isChanged = false

    private let xcodeproj: XcodeProj
    private var pbxproj: PBXProj { xcodeproj.pbxproj }
    private let sourceRoot: Path

    // MARK: Opening

    /// The .xcodeproj for what the person gave: the project itself, or a folder holding exactly one.
    public static func locate(_ given: String?) throws -> String {
        let files = FileManager.default
        let start = given ?? files.currentDirectoryPath
        let url = URL(fileURLWithPath: start).standardizedFileURL
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: url.path, isDirectory: &isFolder) else {
            throw Failure("no such file or folder: \(start)")
        }
        if url.pathExtension == "xcworkspace" {
            throw Failure("\(start) is a workspace; give the .xcodeproj that holds the targets")
        }
        if url.pathExtension == "xcodeproj" {
            return url.path
        }
        guard isFolder.boolValue else {
            throw Failure("\(start) is not an .xcodeproj")
        }
        let found = ((try? files.contentsOfDirectory(atPath: url.path)) ?? [])
            .filter { $0.hasSuffix(".xcodeproj") }
            .sorted()
        switch found.count {
        case 1: return url.appendingPathComponent(found[0]).path
        case 0: throw Failure("no .xcodeproj in \(url.path)")
        default: throw Failure("more than one .xcodeproj in \(url.path): \(found.joined(separator: ", ")); give one")
        }
    }

    public init(path given: String? = nil) throws {
        path = try Self.locate(given)
        do {
            xcodeproj = try XcodeProj(path: Path(path))
        } catch {
            throw Failure("could not read \(path): \(error)")
        }
        sourceRoot = Path(path).parent()
    }

    /// Writes project.pbxproj. The rest of the .xcodeproj is left alone.
    public func save() throws {
        do {
            try xcodeproj.writePBXProj(path: Path(path), override: true, outputSettings: PBXOutputSettings())
        } catch {
            throw Failure("could not write \(path): \(error)")
        }
    }

    // MARK: Reading

    private enum Phase: String { case link, embed }

    private struct Item {
        let target: PBXNativeTarget
        let phase: Phase
        let buildPhase: PBXBuildPhase
        let buildFile: PBXBuildFile
        let name: String
        let kind: String
        let path: String
        /// The file or package product the build file points at.
        let key: String
        var sign: Bool { buildFile.attributes?.contains("CodeSignOnCopy") ?? false }
    }

    /// Targets in the order of the project, which is the order Xcode shows.
    private var nativeTargets: [PBXNativeTarget] {
        (pbxproj.rootObject?.targets ?? []).compactMap { $0 as? PBXNativeTarget }
    }

    private func selected(_ names: [String]) throws -> [PBXNativeTarget] {
        let all = nativeTargets
        guard !names.isEmpty else { return all }
        for name in names where !all.contains(where: { $0.name == name }) {
            let known = all.map(\.name).sorted().joined(separator: ", ")
            throw Failure("no target named \(name); targets: \(known)")
        }
        return all.filter { names.contains($0.name) }
    }

    private func isEmbedPhase(_ phase: PBXBuildPhase) -> Bool {
        guard let copy = phase as? PBXCopyFilesBuildPhase else { return false }
        return copy.dstSubfolderSpec == .frameworks || copy.dstSubfolder == .frameworks
    }

    private func items(of target: PBXNativeTarget) -> [Item] {
        var result: [Item] = []
        for buildPhase in target.buildPhases {
            let phase: Phase
            if buildPhase is PBXFrameworksBuildPhase {
                phase = .link
            } else if isEmbedPhase(buildPhase) {
                phase = .embed
            } else {
                continue
            }
            for buildFile in buildPhase.files ?? [] {
                if let product = buildFile.product {
                    result.append(Item(target: target, phase: phase, buildPhase: buildPhase, buildFile: buildFile,
                                       name: product.productName, kind: "package", path: "",
                                       key: "product:" + product.uuid))
                } else if let file = buildFile.file {
                    let raw = file.path ?? file.name ?? ""
                    let name = (raw as NSString).lastPathComponent
                    guard !name.isEmpty else { continue }
                    result.append(Item(target: target, phase: phase, buildPhase: buildPhase, buildFile: buildFile,
                                       name: name, kind: Self.kind(of: name), path: shownPath(of: file, raw: raw),
                                       key: "file:" + file.uuid))
                }
            }
        }
        return result
    }

    private static func kind(of name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "framework": return "framework"
        case "xcframework": return "xcframework"
        case "a", "dylib", "tbd": return "library"
        default: return "other"
        }
    }

    /// The same on every Mac: relative to the project's folder, or named after Xcode's own root.
    private func shownPath(of file: PBXFileElement, raw: String) -> String {
        if let full = try? file.fullPath(sourceRoot: sourceRoot) {
            let root = sourceRoot.absolute().string
            let text = full.absolute().string
            if text.hasPrefix(root + "/") { return String(text.dropFirst(root.count + 1)) }
            return text
        }
        if let tree = file.sourceTree, tree != .group, tree != .sourceRoot, tree != .absolute, tree != .none {
            return "\(tree.description)/\(raw)"
        }
        return raw
    }

    private func embedState(_ key: String, in items: [Item]) -> Embed {
        let embedded = items.filter { $0.phase == .embed && $0.key == key }
        if embedded.isEmpty { return .none }
        return embedded.contains(where: \.sign) ? .embedAndSign : .embed
    }

    public func targets() -> [TargetInfo] {
        nativeTargets.map { target in
            let all = items(of: target)
            let type = (target.productType?.rawValue ?? "").replacingOccurrences(of: "com.apple.product-type.", with: "")
            return TargetInfo(name: target.name, type: type,
                              linked: all.filter { $0.phase == .link }.count,
                              embedded: all.filter { $0.phase == .embed }.count)
        }
        .sorted { $0.name < $1.name }
    }

    /// One row per linked item, then what is embedded without being linked. Sorted by target, name, path.
    public func frameworks(targets names: [String] = []) throws -> [LinkedFramework] {
        var rows: [LinkedFramework] = []
        for target in try selected(names) {
            let all = items(of: target)
            let linked = all.filter { $0.phase == .link }
            for item in linked {
                rows.append(LinkedFramework(target: target.name, name: item.name, kind: item.kind, path: item.path,
                                            linked: true, embed: embedState(item.key, in: all)))
            }
            var seen = Set(linked.map(\.key))
            for item in all where item.phase == .embed && seen.insert(item.key).inserted {
                rows.append(LinkedFramework(target: target.name, name: item.name, kind: item.kind, path: item.path,
                                            linked: false, embed: embedState(item.key, in: all)))
            }
        }
        return rows.sorted {
            ($0.target, $0.name.lowercased(), $0.name, $0.path) < ($1.target, $1.name.lowercased(), $1.name, $1.path)
        }
    }

    // MARK: Duplicates

    /// Groups of items sharing a name, each in the order of the project.
    private func duplicateGroups(targets names: [String], acrossTargets: Bool) throws -> [[Item]] {
        let chosen = try selected(names)
        var groups: [[Item]] = []
        func collect(_ items: [Item]) {
            var order: [String] = []
            var byName: [String: [Item]] = [:]
            for item in items {
                if byName[item.name] == nil { order.append(item.name) }
                byName[item.name, default: []].append(item)
            }
            for name in order { if let group = byName[name], group.count > 1 { groups.append(group) } }
        }
        if acrossTargets {
            collect(chosen.flatMap { items(of: $0).filter { $0.phase == .link } })
        } else {
            for target in chosen { collect(items(of: target).filter { $0.phase == .link }) }
        }
        for target in chosen { collect(items(of: target).filter { $0.phase == .embed }) }
        return groups
    }

    /// A name linked or embedded more than once in one target; with `acrossTargets`, linked more than once in the project.
    public func duplicates(targets names: [String] = [], acrossTargets: Bool = false) throws -> [Duplicate] {
        try duplicateGroups(targets: names, acrossTargets: acrossTargets).map { group in
            var targets: [String] = []
            for item in group where !targets.contains(item.target.name) { targets.append(item.target.name) }
            return Duplicate(name: group[0].name, phase: group[0].phase.rawValue, targets: targets.sorted(),
                             count: group.count, paths: group.map(\.path))
        }
        .sorted { ($0.phase, $0.name.lowercased(), $0.name, $0.targets.joined()) < ($1.phase, $1.name.lowercased(), $1.name, $1.targets.joined()) }
    }

    private func remove(_ item: Item) {
        item.buildPhase.files?.removeAll { $0 === item.buildFile }
        pbxproj.delete(object: item.buildFile)
        isChanged = true
    }

    /// Leaves one of each duplicate. An embedded copy follows the linked one that stays.
    public func removeDuplicates(keep: Keep = .first, targets names: [String] = [], acrossTargets: Bool = false) throws -> [Removal] {
        var removed: [Removal] = []
        func drop(_ item: Item) {
            remove(item)
            removed.append(Removal(target: item.target.name, name: item.name, phase: item.phase.rawValue, path: item.path))
        }

        var unlinked: [(target: PBXNativeTarget, name: String)] = []
        for group in try duplicateGroups(targets: names, acrossTargets: acrossTargets) where group[0].phase == .link {
            let kept = keep == .first ? group.first! : group.last!
            for item in group where item.buildFile !== kept.buildFile {
                drop(item)
                unlinked.append((item.target, item.name))
            }
        }
        // A target that no longer links a name should not go on embedding it.
        for (target, name) in unlinked {
            let all = items(of: target)
            guard !all.contains(where: { $0.phase == .link && $0.name == name }) else { continue }
            for item in all where item.phase == .embed && item.name == name { drop(item) }
        }
        // Embedded twice: keep the copy of the file that is still linked.
        for group in try duplicateGroups(targets: names, acrossTargets: false) where group[0].phase == .embed {
            let linkedKeys = Set(items(of: group[0].target).filter { $0.phase == .link }.map(\.key))
            let preferred = group.filter { linkedKeys.contains($0.key) }
            let pool = preferred.isEmpty ? group : preferred
            let kept = keep == .first ? pool.first! : pool.last!
            for item in group where item.buildFile !== kept.buildFile { drop(item) }
        }
        return removed.sorted { ($0.target, $0.phase, $0.name, $0.path) < ($1.target, $1.phase, $1.name, $1.path) }
    }

    // MARK: Embedding

    /// Sets how the named frameworks are embedded. A name is the file name, with or without its extension.
    /// Throws, changing nothing, when a name is not found or is in several targets and none was chosen.
    public func setEmbed(_ embed: Embed, frameworks names: [String], targets targetNames: [String] = [],
                         allTargets: Bool = false) throws -> [EmbedChange] {
        let chosen = try selected(targetNames)
        var wanted: [String] = []
        for name in names where !wanted.contains(name) { wanted.append(name) }
        guard !wanted.isEmpty else { throw Failure("no framework named") }

        var plan: [(target: PBXNativeTarget, item: Item)] = []
        var missing: [String] = []
        for name in wanted {
            var matches: [(target: PBXNativeTarget, item: Item)] = []
            for target in chosen {
                var seen = Set<String>()
                for item in items(of: target) where Self.matches(item.name, name) && seen.insert(item.key).inserted {
                    matches.append((target, item))
                }
            }
            if matches.isEmpty { missing.append(name); continue }
            var inTargets: [String] = []
            for match in matches where !inTargets.contains(match.target.name) { inTargets.append(match.target.name) }
            if inTargets.count > 1, targetNames.isEmpty, !allTargets {
                throw Failure("\(name) is in \(inTargets.count) targets (\(inTargets.sorted().joined(separator: ", "))); pass --target or --all-targets")
            }
            for match in matches where !plan.contains(where: { $0.target === match.target && $0.item.key == match.item.key }) {
                plan.append(match)
            }
        }
        guard missing.isEmpty else {
            throw Failure("not found in the project: \(missing.joined(separator: ", ")); see `xcode-frameworks list`")
        }

        var changes: [EmbedChange] = []
        for (target, item) in plan {
            let before = embedState(item.key, in: items(of: target))
            apply(embed, to: item, in: target)
            changes.append(EmbedChange(target: target.name, name: item.name, path: item.path,
                                       from: before, to: embed, changed: before != embed))
        }
        return changes.sorted { ($0.target, $0.name.lowercased(), $0.name, $0.path) < ($1.target, $1.name.lowercased(), $1.name, $1.path) }
    }

    private static func matches(_ fileName: String, _ wanted: String) -> Bool {
        fileName == wanted || (fileName as NSString).deletingPathExtension == wanted
    }

    private func apply(_ embed: Embed, to item: Item, in target: PBXNativeTarget) {
        var existing = items(of: target).filter { $0.phase == .embed && $0.key == item.key }
        if embed == .none {
            existing.forEach(remove)
            return
        }
        // One copy is enough.
        while existing.count > 1 { remove(existing.removeLast()) }

        if let current = existing.first {
            var attributes = current.buildFile.attributes ?? []
            let signed = attributes.contains("CodeSignOnCopy")
            if embed == .embedAndSign, !signed { attributes.insert("CodeSignOnCopy", at: 0) }
            if embed == .embed, signed { attributes.removeAll { $0 == "CodeSignOnCopy" } }
            guard attributes != (current.buildFile.attributes ?? []) else { return }
            var settings = current.buildFile.settings ?? [:]
            settings["ATTRIBUTES"] = attributes.isEmpty ? nil : .array(attributes)
            current.buildFile.settings = settings.isEmpty ? nil : settings
            isChanged = true
            return
        }

        // What Xcode itself writes for the three choices of its General tab.
        var attributes: [String] = embed == .embedAndSign ? ["CodeSignOnCopy"] : []
        if item.buildFile.product == nil { attributes.append("RemoveHeadersOnCopy") }
        let copy = PBXBuildFile(file: item.buildFile.file, product: item.buildFile.product,
                                settings: attributes.isEmpty ? nil : ["ATTRIBUTES": .array(attributes)])
        pbxproj.add(object: copy)
        let phase = embedPhase(of: target)
        phase.files = (phase.files ?? []) + [copy]
        isChanged = true
    }

    private func embedPhase(of target: PBXNativeTarget) -> PBXCopyFilesBuildPhase {
        if let phase = target.buildPhases.first(where: isEmbedPhase) as? PBXCopyFilesBuildPhase { return phase }
        // Newer Xcode names the folder; older Xcode numbers it. Follow what the project already does.
        let named = pbxproj.copyFilesBuildPhases.contains { $0.dstSubfolder != nil }
        let phase = PBXCopyFilesBuildPhase(dstPath: "",
                                           dstSubfolderSpec: named ? nil : .frameworks,
                                           dstSubfolder: named ? .frameworks : nil,
                                           name: "Embed Frameworks")
        pbxproj.add(object: phase)
        target.buildPhases.append(phase)
        return phase
    }
}
