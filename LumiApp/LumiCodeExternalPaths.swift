import Foundation
import KernelCore
import LumiFactory
import ProviderProject

@MainActor
enum LumiCodeExternalPaths {
    static func open(_ url: URL, kernel: KernelCoreContainer) {
        guard url.isFileURL else { return }
        Task { @MainActor in
            await openPath(url.standardizedFileURL.path, kernel: kernel)
        }
    }

    @discardableResult
    static func openPath(_ path: String, kernel: KernelCoreContainer) async -> Bool {
        let expanded = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded.path, isDirectory: &isDirectory) else {
            return false
        }
        guard let project = kernel.resolveProvider((any ProjectProviding).self) else {
            return false
        }

        if isDirectory.boolValue {
            return await KernelFactory.openExternalPath(expanded.path, kernel: kernel)
        }

        let parentPath = expanded.deletingLastPathComponent().path
        let currentRoot = project.currentProject.map { $0.path } ?? ""
        if currentRoot != parentPath {
            let alreadyInside = !currentRoot.isEmpty
                && expanded.path.hasPrefix(currentRoot.hasSuffix("/") ? currentRoot : currentRoot + "/")
            if !alreadyInside {
                do {
                    try await project.openProject(at: parentPath, reason: .externalOpen)
                } catch {
                    return false
                }
            }
        }
        project.pinFile(expanded)
        return true
    }
}
