import AppKit
import Foundation
import KernelCore
import LumiFactory
import PluginProjectFileTree
import ProviderContentView
import ProviderEditor
import ProviderProject
import ProviderRailView
import ProviderRootView
import SwiftTreeSitter
import SwiftUI
import XCTest
import EditorLanguageRuntime
@testable import LumiCode

@MainActor
final class LumiCodeTests: XCTestCase {
    private var tempDirectories: [URL] = []

    override func tearDown() async throws {
        for url in tempDirectories {
            try? FileManager.default.removeItem(at: url)
        }
        tempDirectories.removeAll()
        try await super.tearDown()
    }

    private func makeTempDirectory(_ prefix: String = "LumiCodeTests") -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        tempDirectories.append(resolved)
        return resolved
    }

    private func bootIsolatedKernel() async throws -> (KernelBootstrapper, KernelCoreContainer) {
        let dataRoot = makeTempDirectory("LumiCodeKernelData")
        let manifest = LumiCodeAssembly.makeManifest(dataRootDirectory: dataRoot)
        let bootstrapper = KernelBootstrapper(manifest: manifest)
        addTeardownBlock { @MainActor in
            await bootstrapper.shutdown()
        }
        await bootstrapper.boot()
        guard let kernel = bootstrapper.kernel else {
            XCTFail("Kernel failed to boot: \(bootstrapper.state)")
            throw NSError(domain: "LumiCodeTests", code: 1)
        }
        return (bootstrapper, kernel)
    }

    private func waitUntil(
        timeoutNanoseconds: UInt64 = 5_000_000_000,
        _ condition: @MainActor () -> Bool
    ) async -> Bool {
        if condition() { return true }
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
        while DispatchTime.now().uptimeNanoseconds < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if condition() { return true }
        }
        return condition()
    }

    // MARK: - Manifest

    func testProductionManifestDeclaresMinimalEditorAssembly() {
        let manifest = LumiCodeAssembly.makeManifest(dataRootDirectory: makeTempDirectory())
        let plugins = manifest.makePlugins()

        XCTAssertEqual(plugins.map(\.id), LumiCodeAssembly.pluginIDs)
        XCTAssertEqual(Set(plugins.map(\.id)).count, plugins.count, "plugin ids must be unique")

        let pluginIDSet = Set(plugins.map(\.id))
        for plugin in plugins {
            for dep in plugin.dependencies {
                XCTAssertTrue(pluginIDSet.contains(dep), "\(plugin.id) missing dependency \(dep)")
            }
        }

        XCTAssertFalse(manifest.features.showsSettingsToolbarButton)
        XCTAssertNil(manifest.features.statusBar)
        XCTAssertTrue(manifest.features.skipsSharedRootViewWiring)
        XCTAssertFalse(manifest.features.appliesWindowContentIdentifiers)
        XCTAssertNotNil(manifest.features.openExternalPath)
        XCTAssertTrue(manifest.features.opensMainWindowOnLaunch)
        XCTAssertFalse(manifest.features.suppressesMainWindowOnLaunch)
        XCTAssertNotNil(manifest.makeLoadingBrandOverlay)
        XCTAssertNotNil(manifest.makeRootViewProvider)
    }

    func testUnitTestHostManifestDoesNotOpenWindowsOrBootEditorPlugins() {
        XCTAssertTrue(LumiCodeAssembly.isRunningUnitTests)
        let manifest = LumiCodeAssembly.makeUnitTestHostManifest()
        XCTAssertTrue(manifest.makePlugins().isEmpty)
        XCTAssertFalse(manifest.features.opensMainWindowOnLaunch)
        XCTAssertTrue(manifest.features.suppressesMainWindowOnLaunch)
        XCTAssertFalse(manifest.features.reopensMainWindowOnActivate)
    }

    func testPluginPoliciesKeepEditorAlwaysOnAndAvoidDisabledPlugins() {
        let manifest = LumiCodeAssembly.makeManifest(dataRootDirectory: makeTempDirectory())
        for plugin in manifest.makePlugins() {
            XCTAssertNotEqual(plugin.metadata.policy, .disabled, "\(plugin.id) should not be disabled")
        }
    }

    // MARK: - Kernel Boot & Layout Providers

    func testBootedKernelInstallsFileTreeRailAndEditorContentWithoutChatOrToolbar() async throws {
        let (_, kernel) = try await bootIsolatedKernel()

        XCTAssertNotNil(kernel.resolveProvider((any ProjectProviding).self))
        XCTAssertNotNil(kernel.resolveProvider((any ContentViewProviding).self))
        XCTAssertNotNil(kernel.resolveProvider(EditorProviding.self))
        XCTAssertNotNil(kernel.resolveProvider(EditorSurfaceProviding.self))

        let rail = try XCTUnwrap(kernel.resolveProvider((any RailViewProviding).self))
        XCTAssertTrue(rail.tabs.contains(where: { $0.id == ProjectFileTreePlugin.railTabID }), "explorer tab exists before opening folder")
        XCTAssertEqual(rail.visibleCategories, Set([.fileTree]), "only fileTree rail category is visible")
        XCTAssertEqual(rail.activeTabID, ProjectFileTreePlugin.railTabID)
        XCTAssertTrue(rail.hasVisibleTabs)

        let root = try XCTUnwrap(kernel.resolveProvider((any RootViewProviding).self))
        XCTAssertTrue(root.isRailViewVisible)
        XCTAssertNotNil(root.view(for: .rail) ?? root.view(for: .content))
        XCTAssertTrue(root.isContentFooterViewHidden)
        XCTAssertNil(root.trailingPane)
        XCTAssertNil(root.view(for: .toolbar))
    }

    // MARK: - Project, File Tree Selection & Editor Document Sync

    func testOpenFolderAndSelectFilesUpdatesActiveEditorDocument() async throws {
        let (_, kernel) = try await bootIsolatedKernel()
        let project = try XCTUnwrap(kernel.resolveProvider((any ProjectProviding).self))
        let editor = try XCTUnwrap(kernel.resolveProvider(EditorProviding.self))

        let folder = makeTempDirectory("SampleProject")
        let swiftFile = folder.appendingPathComponent("main.swift")
        let jsonFile = folder.appendingPathComponent("config.json")
        let swiftSource = "import Foundation\n\nfunc greet(name: String) -> String {\n    return \"Hello, \\(name)\"\n}\n"
        try swiftSource.write(to: swiftFile, atomically: true, encoding: .utf8)
        try "{\"name\": \"LumiCode\", \"version\": 1}".write(to: jsonFile, atomically: true, encoding: .utf8)

        XCTAssertNil(project.currentProject)
        XCTAssertNil(project.currentFileURL)

        try await project.openProject(at: folder.path, reason: .userSelected)
        XCTAssertNotNil(project.currentProject)
        XCTAssertEqual(
            URL(fileURLWithPath: project.currentProject!.path).standardizedFileURL.path,
            folder.standardizedFileURL.path
        )
        XCTAssertNil(project.currentFileURL, "opening a folder alone should not select a file")

        project.pinFile(swiftFile)
        XCTAssertEqual(project.currentFileURL?.standardizedFileURL, swiftFile.standardizedFileURL)
        XCTAssertTrue(project.openFileURLs.contains(swiftFile.standardizedFileURL))

        let swiftOpened = await waitUntil {
            editor.documents.activeDocument?.uri.standardizedFileURL == swiftFile.standardizedFileURL
        }
        XCTAssertTrue(swiftOpened, "pinning main.swift must open it in EditorProviding")
        XCTAssertEqual(editor.documents.activeDocument?.languageID, "swift")

        let snapshot = try await editor.documents.snapshot(documentID: editor.documents.activeDocument!.id)
        XCTAssertTrue(snapshot.text.contains("func greet"))

        project.pinFile(jsonFile)
        XCTAssertTrue(project.openFileURLs.contains(jsonFile.standardizedFileURL))
        let jsonOpened = await waitUntil {
            editor.documents.activeDocument?.uri.standardizedFileURL == jsonFile.standardizedFileURL
        }
        XCTAssertTrue(jsonOpened, "pinning config.json must switch active editor document")
        XCTAssertEqual(editor.documents.activeDocument?.languageID, "json")

        project.closeFile(jsonFile)
        XCTAssertFalse(project.openFileURLs.contains(jsonFile.standardizedFileURL))
    }

    // MARK: - Syntax Highlighting

    func testBuiltInLanguagesRegisterTreeSitterGrammarsAndHighlightQueries() async throws {
        let (_, kernel) = try await bootIsolatedKernel()
        _ = try XCTUnwrap(kernel.resolveProvider(EditorProviding.self))

        let registry = LanguageRegistry.shared
        for languageId in ["swift", "javascript", "typescript", "json", "markdown", "python", "shellscript", "yaml"] {
            XCTAssertNotNil(registry.descriptor(for: languageId), "missing language descriptor \(languageId)")
            let ctx = try XCTUnwrap(registry.context(for: languageId))
            XCTAssertNotNil(registry.treeSitterLanguage(for: ctx), "missing tree-sitter grammar for \(languageId)")
            XCTAssertNotNil(registry.highlightQuery(for: ctx), "missing highlight query for \(languageId)")
        }

        XCTAssertEqual(registry.detectLanguage(url: URL(fileURLWithPath: "/tmp/a.swift")).languageId, "swift")
        XCTAssertEqual(registry.detectLanguage(url: URL(fileURLWithPath: "/tmp/a.py")).languageId, "python")
        XCTAssertEqual(registry.detectLanguage(url: URL(fileURLWithPath: "/tmp/a.yml")).languageId, "yaml")
        XCTAssertEqual(registry.detectLanguage(url: URL(fileURLWithPath: "/tmp/a.sh")).languageId, "shellscript")
    }

    func testSwiftAndJSONSourcesProduceKeywordHighlightCaptures() async throws {
        let (_, kernel) = try await bootIsolatedKernel()
        _ = try XCTUnwrap(kernel.resolveProvider(EditorProviding.self))

        let registry = LanguageRegistry.shared

        func captureNames(fileExtension: String, source: String) async throws -> [String] {
            let ctx = registry.detectLanguage(url: URL(fileURLWithPath: "/tmp/sample.\(fileExtension)"))
            let language = try XCTUnwrap(registry.treeSitterLanguage(for: ctx))
            let query = try XCTUnwrap(registry.highlightQuery(for: ctx))
            let parser = Parser()
            try parser.setLanguage(language)
            let tree = try XCTUnwrap(parser.parse(source))
            let cursor = query.execute(in: tree)
            var names: [String] = []
            while let capture = cursor.nextCapture() {
                if let name = capture.name {
                    names.append(name)
                }
            }
            return names
        }

        let swiftNames = try await captureNames(
            fileExtension: "swift",
            source: "func add(a: Int, b: Int) -> Int {\n    return a + b\n}\n"
        )
        XCTAssertFalse(swiftNames.isEmpty)
        XCTAssertTrue(swiftNames.contains(where: { $0.hasPrefix("keyword") }), "Swift captures: \(Set(swiftNames))")

        let jsonNames = try await captureNames(
            fileExtension: "json",
            source: "{\"enabled\": true, \"count\": 3}"
        )
        XCTAssertFalse(jsonNames.isEmpty)
    }

    // MARK: - External Path Opening

    func testExternalOpenPathHandlesMissingPathsDirectoriesAndFiles() async throws {
        let (_, kernel) = try await bootIsolatedKernel()
        let project = try XCTUnwrap(kernel.resolveProvider((any ProjectProviding).self))

        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString)/nope.swift").path
        let missingResult = await LumiCodeExternalPaths.openPath(missing, kernel: kernel)
        XCTAssertFalse(missingResult)

        let folder = makeTempDirectory("ExternalFolder")
        let nestedDir = folder.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        let file = nestedDir.appendingPathComponent("App.swift")
        try "let value = 1\n".write(to: file, atomically: true, encoding: .utf8)

        let dirResult = await LumiCodeExternalPaths.openPath(folder.path, kernel: kernel)
        XCTAssertTrue(dirResult)
        XCTAssertEqual(
            URL(fileURLWithPath: try XCTUnwrap(project.currentProject?.path)).standardizedFileURL.path,
            folder.standardizedFileURL.path
        )

        let fileResult = await LumiCodeExternalPaths.openPath(file.path, kernel: kernel)
        XCTAssertTrue(fileResult)
        XCTAssertEqual(project.currentFileURL?.standardizedFileURL, file.standardizedFileURL)
        XCTAssertTrue(project.openFileURLs.contains(file.standardizedFileURL))

        let outsideDir = makeTempDirectory("OutsideProject")
        let outsideFile = outsideDir.appendingPathComponent("other.py")
        try "print('hi')\n".write(to: outsideFile, atomically: true, encoding: .utf8)
        let outsideResult = await LumiCodeExternalPaths.openPath(outsideFile.path, kernel: kernel)
        XCTAssertTrue(outsideResult)
        XCTAssertEqual(project.currentFileURL?.standardizedFileURL, outsideFile.standardizedFileURL)
        XCTAssertEqual(
            URL(fileURLWithPath: try XCTUnwrap(project.currentProject?.path)).standardizedFileURL.path,
            outsideDir.standardizedFileURL.path
        )
    }

    // MARK: - Offscreen Root Window View Rendering

    func testHostRootWindowViewRendersOffscreenWithFolderAndEditor() async throws {
        let (bootstrapper, kernel) = try await bootIsolatedKernel()
        let project = try XCTUnwrap(kernel.resolveProvider((any ProjectProviding).self))
        let editor = try XCTUnwrap(kernel.resolveProvider(EditorProviding.self))
        let content = try XCTUnwrap(kernel.resolveProvider((any ContentViewProviding).self))
        let surface = try XCTUnwrap(kernel.resolveProvider(EditorSurfaceProviding.self))

        let folder = makeTempDirectory("RenderProject")
        let nested = folder.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let sourceFile = nested.appendingPathComponent("Hello.swift")
        try "import Foundation\n\nlet answer: Int = 42\n".write(to: sourceFile, atomically: true, encoding: .utf8)
        try "# Title\n".write(to: folder.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

        try await project.openProject(at: folder.path, reason: .userSelected)
        project.pinFile(sourceFile)
        let opened = await waitUntil {
            editor.documents.activeDocument?.uri.standardizedFileURL == sourceFile.standardizedFileURL
        }
        XCTAssertTrue(opened)

        let hostingView = NSHostingView(
            rootView: AnyView(HostRootWindowView(bootstrapper: bootstrapper).frame(width: 1280, height: 820))
        )
        hostingView.frame = NSRect(x: 0, y: 0, width: 1280, height: 820)
        hostingView.layoutSubtreeIfNeeded()

        let contentHostingView = NSHostingView(rootView: content.makeContentView())
        contentHostingView.frame = NSRect(x: 0, y: 0, width: 960, height: 720)
        contentHostingView.layoutSubtreeIfNeeded()

        try await Task.sleep(nanoseconds: 300_000_000)
        hostingView.layoutSubtreeIfNeeded()
        contentHostingView.layoutSubtreeIfNeeded()

        XCTAssertNotNil(bootstrapper.kernel)
        XCTAssertEqual(hostingView.bounds.size.width, 1280)
        XCTAssertEqual(contentHostingView.bounds.size.height, 720)
        _ = surface.makeEditorView()

        hostingView.removeFromSuperview()
        contentHostingView.removeFromSuperview()
    }
}
