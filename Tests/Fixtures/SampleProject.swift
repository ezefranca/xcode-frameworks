import Foundation
import PathKit
import XcodeProj

/// A made-up project for the tests.
///
/// App (application) links, in this order:
///   Vendor/Alpha.xcframework, Other/Alpha.xcframework, Vendor/Beta.framework, Vendor/Beta.framework again,
///   the package product Gamma, Vendor/Delta.framework, usr/lib/libz.tbd from the SDK
/// App embeds: Vendor/Alpha.xcframework (signed), Other/Alpha.xcframework (signed), Vendor/Beta.framework (not signed)
/// Kit (framework) links Vendor/Beta.framework and has no embed phase.
public enum SampleProject {
    /// Writes Sample.xcodeproj into a new temporary folder and returns that folder.
    public static func make(namedEmbedFolder: Bool = false) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("xcode-frameworks-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        func file(_ path: String, tree: PBXSourceTree = .group) -> PBXFileReference {
            PBXFileReference(sourceTree: tree, name: nil, path: path)
        }
        let alpha = file("Alpha.xcframework")
        let beta = file("Beta.framework")
        let delta = file("Delta.framework")
        let otherAlpha = file("Alpha.xcframework")
        let libz = file("usr/lib/libz.tbd", tree: .sdkRoot)
        let vendor = PBXGroup(children: [alpha, beta, delta], sourceTree: .group, path: "Vendor")
        let other = PBXGroup(children: [otherAlpha], sourceTree: .group, path: "Other")
        let main = PBXGroup(children: [vendor, other, libz], sourceTree: .group)

        let gamma = XCSwiftPackageProductDependency(productName: "Gamma")

        func sign(_ file: PBXFileReference, _ attributes: [String]) -> PBXBuildFile {
            PBXBuildFile(file: file, settings: ["ATTRIBUTES": .array(attributes)])
        }
        let appLinks = [
            PBXBuildFile(file: alpha), PBXBuildFile(file: otherAlpha), PBXBuildFile(file: beta),
            PBXBuildFile(file: beta), PBXBuildFile(product: gamma), PBXBuildFile(file: delta), PBXBuildFile(file: libz),
        ]
        let appEmbeds = [
            sign(alpha, ["CodeSignOnCopy", "RemoveHeadersOnCopy"]),
            sign(otherAlpha, ["CodeSignOnCopy", "RemoveHeadersOnCopy"]),
            sign(beta, ["RemoveHeadersOnCopy"]),
        ]
        let kitLinks = [PBXBuildFile(file: beta)]

        let appLinkPhase = PBXFrameworksBuildPhase(files: appLinks)
        let appEmbedPhase = PBXCopyFilesBuildPhase(dstPath: "",
                                                   dstSubfolderSpec: namedEmbedFolder ? nil : .frameworks,
                                                   dstSubfolder: namedEmbedFolder ? .frameworks : nil,
                                                   name: "Embed Frameworks", files: appEmbeds)
        let kitLinkPhase = PBXFrameworksBuildPhase(files: kitLinks)

        func configurations() -> (XCConfigurationList, [XCBuildConfiguration]) {
            let debug = XCBuildConfiguration(name: "Debug")
            return (XCConfigurationList(buildConfigurations: [debug], defaultConfigurationName: "Debug"), [debug])
        }
        let (projectList, projectConfigs) = configurations()
        let (appList, appConfigs) = configurations()
        let (kitList, kitConfigs) = configurations()

        let app = PBXNativeTarget(name: "App", buildConfigurationList: appList,
                                  buildPhases: [appLinkPhase, appEmbedPhase], productName: "App", productType: .application)
        app.packageProductDependencies = [gamma]
        let kit = PBXNativeTarget(name: "Kit", buildConfigurationList: kitList,
                                  buildPhases: [kitLinkPhase], productName: "Kit", productType: .framework)

        let project = PBXProject(name: "Sample", buildConfigurationList: projectList, compatibilityVersion: "Xcode 14.0",
                                 preferredProjectObjectVersion: nil, minimizedProjectReferenceProxies: nil,
                                 mainGroup: main, targets: [app, kit])

        var objects: [PBXObject] = [alpha, beta, delta, otherAlpha, libz, vendor, other, main, gamma,
                                    appLinkPhase, appEmbedPhase, kitLinkPhase, projectList, appList, kitList,
                                    app, kit, project]
        objects += appLinks + appEmbeds + kitLinks
        objects += projectConfigs + appConfigs + kitConfigs
        let pbxproj = PBXProj(rootObject: project, objects: objects)

        let xcodeproj = XcodeProj(workspace: XCWorkspace(), pbxproj: pbxproj)
        try xcodeproj.write(path: Path(folder.appendingPathComponent("Sample.xcodeproj").path))
        return folder
    }

    public static func pbxproj(in folder: URL) throws -> String {
        try String(contentsOf: folder.appendingPathComponent("Sample.xcodeproj/project.pbxproj"), encoding: .utf8)
    }
}
