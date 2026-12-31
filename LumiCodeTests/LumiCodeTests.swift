import AppKit
import Foundation
import KernelCore
import LumiFactory
import LumiThemePack
import PluginProjectFileTree
import PluginSettingGeneral
import ProviderContentView
import ProviderEditor
import ProviderProject
import ProviderRailView
import ProviderRootView
import ProviderSettingView
import ProviderTheme
import ProviderToolbar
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
        XCTAssertNotNil(manifest.features.checkForUpdates)
        XCTAssertTrue(LumiCodeAssembly.pluginIDs.contains("com.coffic.lumicode.plugin.setting-general"))
        XCTAssertTrue(manifest.features.opensMainWindowOnLaunch)
        XCTAssertFalse(manifest.features.suppressesMainWindowOnLaunch)
        XCTAssertNotNil(manifest.makeLoadingBrandOverlay)
        XCTAssertNotNil(manifest.makeRootViewProvider)
        XCTAssertFalse(manifest.identity.settingsWindowID.isEmpty)
        XCTAssertEqual(manifest.identity.settingsWindowDefaultSize.width, 960)
        XCTAssertEqual(manifest.theme.storageDirectoryName, "ThemeManager")
        XCTAssertEqual(Set(LumiCodeAssembly.catalogThemeIDs), Set(LumiThemeCatalog.all.map(\.id)))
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

    func testBootedKernelInstallsFileTreeRailToolbarAndEditorContent() async throws {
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
        XCTAssertFalse(root.isContentFooterViewHidden, "bottom terminal panel is visible by default")
        XCTAssertNotNil(root.contentFooterView, "panel bottom container must be installed in content footer")
        XCTAssertNil(root.trailingPane)
        XCTAssertNotNil(root.view(for: .toolbar), "workbench toolbar must be installed for the top-right settings button")
    }

    // MARK: - Settings Window & Theme System

    func testSettingsProviderExposesGeneralAppearanceAndProjectsEntriesAndRendersOffscreen() async throws {
        let (_, kernel) = try await bootIsolatedKernel()
        let settings = try XCTUnwrap(kernel.resolveProvider((any SettingViewProviding).self))

        XCTAssertFalse(settings is DefaultSettingViewProviding, "PluginSettingView must replace the baseline settings provider")

        let orders = settings.entries.map(\.order)
        XCTAssertEqual(orders, orders.sorted(), "settings entries should be ordered")
        let generalEntry = try XCTUnwrap(settings.entries.first(where: { $0.id == LumiCodeGeneralSettings.entryID }))
        XCTAssertFalse(generalEntry.title.isEmpty)
        XCTAssertEqual(generalEntry.order, 1)
        XCTAssertEqual(generalEntry.systemImage, "gearshape")
        XCTAssertTrue(settings.entries.contains(where: { $0.id == "appearance" }))
        let pluginManagerEntry = try XCTUnwrap(settings.entries.first(where: { $0.id == "plugin-manager" }))
        XCTAssertEqual(pluginManagerEntry.order, 3)
        XCTAssertEqual(pluginManagerEntry.systemImage, "puzzlepiece.extension")
        XCTAssertFalse(pluginManagerEntry.title.isEmpty)
        let projectsEntryID = "com.coffic.lumi.plugin.projects.settings"
        XCTAssertTrue(settings.entries.contains(where: { $0.id == projectsEntryID }))
        XCTAssertEqual(settings.entries.first?.id, LumiCodeGeneralSettings.entryID)
        XCTAssertEqual(settings.selectedEntryID, "general", "General (order 1) is the default settings entry")

        settings.selectEntry(id: projectsEntryID)
        XCTAssertEqual(settings.selectedEntryID, projectsEntryID)
        settings.selectEntry(id: "appearance")
        XCTAssertEqual(settings.selectedEntryID, "appearance")
        settings.selectEntry(id: pluginManagerEntry.id)
        XCTAssertEqual(settings.selectedEntryID, pluginManagerEntry.id)

        let pluginManagerHostingView = NSHostingView(
            rootView: pluginManagerEntry.makeDetailView().frame(width: 720, height: 520)
        )
        pluginManagerHostingView.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        pluginManagerHostingView.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 100_000_000)
        pluginManagerHostingView.layoutSubtreeIfNeeded()
        XCTAssertEqual(pluginManagerHostingView.bounds.size.height, 520)
        pluginManagerHostingView.removeFromSuperview()

        settings.selectEntry(id: LumiCodeGeneralSettings.entryID)
        XCTAssertEqual(settings.selectedEntryID, LumiCodeGeneralSettings.entryID)

        let hostingView = NSHostingView(
            rootView: AnyView(settings.makeSettingView().frame(width: 960, height: 560))
        )
        hostingView.frame = NSRect(x: 0, y: 0, width: 960, height: 560)
        hostingView.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 200_000_000)
        hostingView.layoutSubtreeIfNeeded()
        XCTAssertEqual(hostingView.bounds.size.width, 960)
        hostingView.removeFromSuperview()

        let generalHostingView = NSHostingView(rootView: generalEntry.makeDetailView().frame(width: 720, height: 520))
        generalHostingView.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        generalHostingView.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 100_000_000)
        generalHostingView.layoutSubtreeIfNeeded()
        XCTAssertEqual(generalHostingView.bounds.size.height, 520)
        generalHostingView.removeFromSuperview()

        let plugin = try XCTUnwrap(kernel.resolvePlugin(id: LumiCodeGeneralSettings.pluginID) as? SettingGeneralPlugin)
        try plugin.onShutdown(kernel: kernel)
        XCTAssertFalse(settings.entries.contains(where: { $0.id == LumiCodeGeneralSettings.entryID }))
        try plugin.onBoot(kernel: kernel)
        XCTAssertEqual(settings.entries.filter { $0.id == LumiCodeGeneralSettings.entryID }.count, 1)
    }

    // MARK: - Software Updates (Sparkle, Stable only)

    func testAppUpdateFeedURLIsPerArchitectureOnGitHubReleases() {
        let armURL = AppUpdateController.feedURL(forArchitecture: "arm64")
        let x86URL = AppUpdateController.feedURL(forArchitecture: "x86_64")
        XCTAssertEqual(
            armURL.absoluteString,
            "https://github.com/CofficLab/LumiCode/releases/latest/download/appcast-arm64.xml"
        )
        XCTAssertEqual(
            x86URL.absoluteString,
            "https://github.com/CofficLab/LumiCode/releases/latest/download/appcast-x86_64.xml"
        )
        XCTAssertNotEqual(armURL, x86URL)
        XCTAssertEqual(AppUpdateController.currentArchitecture == "arm64" || AppUpdateController.currentArchitecture == "x86_64", true)
        XCTAssertEqual(AppUpdateController.currentFeedURL, AppUpdateController.feedURL(forArchitecture: AppUpdateController.currentArchitecture))
    }

    func testAppUpdateControllerDoesNotStartSparkleDuringUnitTestsAndHonorsStubs() {
        let controller = AppUpdateController()
        controller.unitTestsOverride = true

        var initCount = 0
        controller.updaterInitializationStub = { initCount += 1 }
        controller.start()
        XCTAssertNil(controller.updaterController, "updater must never be created when unitTestsOverride is true")
        XCTAssertEqual(initCount, 0)

        controller.ensureUpdaterInitialized()
        XCTAssertNil(controller.updaterController)
        XCTAssertEqual(initCount, 1, "initialization stub is recorded without touching Sparkle")

        var checkCount = 0
        controller.sparkleCheckStub = { checkCount += 1 }
        controller.checkForUpdates()
        XCTAssertEqual(checkCount, 1)
        XCTAssertNil(controller.updaterController)

        let stubPriorityController = AppUpdateController()
        stubPriorityController.unitTestsOverride = true
        stubPriorityController.sparkleCheckStub = { checkCount += 1 }
        stubPriorityController.checkForUpdates()
        XCTAssertEqual(checkCount, 2, "sparkleCheckStub takes priority without creating Sparkle")
        XCTAssertNil(stubPriorityController.updaterController)

        let guardController = AppUpdateController()
        guardController.unitTestsOverride = true
        guardController.sparkleCheckStub = nil
        guardController.checkForUpdates()
        XCTAssertNil(guardController.updaterController)
    }

    func testManifestCheckForUpdatesFeatureUsesAppUpdateControllerStub() {
        let shared = AppUpdateController.shared
        let previousStub = shared.sparkleCheckStub
        defer { shared.sparkleCheckStub = previousStub }

        var called = 0
        shared.sparkleCheckStub = { called += 1 }
        let manifest = LumiCodeAssembly.makeManifest(dataRootDirectory: makeTempDirectory())
        let check = try? XCTUnwrap(manifest.features.checkForUpdates)
        check?()
        XCTAssertEqual(called, 1)
    }

    func testHostBundleDeclaresSparkleFeedAndPublicKeyAndEmbedsFramework() throws {
        let bundle = Bundle(for: AppUpdateController.self)
        XCTAssertEqual(
            bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
            AppUpdateController.publicEDKey
        )
        XCTAssertEqual(
            bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
            "https://github.com/CofficLab/LumiCode/releases/latest/download/appcast-arm64.xml"
        )
        XCTAssertEqual(bundle.object(forInfoDictionaryKey: "SUEnableAutomaticChecks") as? Bool, true)
        XCTAssertEqual(bundle.object(forInfoDictionaryKey: "SUAutomaticallyUpdate") as? Bool, true)
        XCTAssertEqual(bundle.object(forInfoDictionaryKey: "SUEnableInstallerLauncherService") as? Bool, true)

        let appBundleURL = bundle.bundleURL.pathExtension == "app"
            ? bundle.bundleURL
            : bundle.bundleURL.deletingLastPathComponent()
        let sparkFramework = appBundleURL.appendingPathComponent("Contents/Frameworks/Sparkle.framework")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: sparkFramework.path),
            "Sparkle.framework must be embedded at \(sparkFramework.path)"
        )
    }

    func testThemeCatalogProvidesAll34SelectableThemesAndSelectionPersistsToStorage() async throws {
        let (_, kernel) = try await bootIsolatedKernel()
        let theme = try XCTUnwrap(kernel.resolveProvider((any ThemeProviding).self))
        let defaultTheme = try XCTUnwrap(theme as? DefaultThemeProviding)

        let storageDir = makeTempDirectory("LumiCodeThemeStorage")
        defaultTheme.setStorageDirectory(storageDir)
        let plistURL = storageDir.appendingPathComponent("theme-selection.plist")
        XCTAssertFalse(FileManager.default.fileExists(atPath: plistURL.path))

        let themeIDs = theme.themes.map(\.id)
        XCTAssertEqual(Set(themeIDs).count, themeIDs.count, "registered theme IDs must be unique")
        XCTAssertEqual(LumiThemeContract.selectableThemeCount, 34)
        XCTAssertTrue(
            Set(LumiThemeContract.selectableThemeIDs).isSubset(of: Set(themeIDs)),
            "all 34 Lumi selectable themes (31 catalog + 3 builtin) must be registered"
        )

        final class SelectionEvents {
            var themeIDs: [String] = []
        }
        let events = SelectionEvents()
        let handle = theme.addObserver { event in
            if case .selectionChanged(let id) = event, let id {
                events.themeIDs.append(id)
            }
        }
        defer { handle.cancel() }

        let target = try XCTUnwrap(
            LumiThemeCatalog.all.first(where: { $0.id != theme.selectedThemeId && themeIDs.contains($0.id) })
        )
        try theme.selectTheme(id: target.id)

        XCTAssertEqual(theme.selectedThemeId, target.id)
        XCTAssertEqual(theme.selectedTheme?.id, target.id)
        XCTAssertTrue(events.themeIDs.contains(target.id), "selectionChanged event must be emitted for editor/chrome theme bridges")

        let persisted = await waitUntil {
            guard let data = try? Data(contentsOf: plistURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
            else { return false }
            return plist["selectedThemeID"] == target.id
        }
        XCTAssertTrue(persisted, "selected theme must be persisted to theme-selection.plist")

        XCTAssertThrowsError(try theme.selectTheme(id: "nonexistent-theme-id"))
        XCTAssertEqual(theme.selectedThemeId, target.id)
    }

    func testTopRightSettingsToolbarItemPostsOpenSettingsNotification() async throws {
        let (_, kernel) = try await bootIsolatedKernel()
        let toolbar = try XCTUnwrap(kernel.resolveProvider((any ToolbarProviding).self))

        XCTAssertTrue(toolbar.visibleCategories.contains(.global))
        let item = try XCTUnwrap(toolbar.visibleToolbarItems.first(where: { $0.id == SettingsToolbarPlugin.toolbarItemID }))
        XCTAssertEqual(item.title, "Settings")
        XCTAssertEqual(item.placement, .trailing)
        XCTAssertEqual(item.category, .global)

        let trailingItems = toolbar.visibleToolbarItems
            .filter { $0.placement == .trailing }
            .sorted { $0.order < $1.order }
        XCTAssertEqual(trailingItems.last?.id, item.id, "settings button must sit at the far right of the toolbar")

        XCTAssertEqual(SettingsToolbarPlugin.openSettingsNotificationName, SettingViewNavigation.openSettingsNotification)
        let opened = expectation(description: "openSettings notification posted")
        let token = NotificationCenter.default.addObserver(
            forName: SettingsToolbarPlugin.openSettingsNotificationName,
            object: nil,
            queue: nil
        ) { _ in
            opened.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(token) }

        SettingsToolbarPlugin.postOpenSettings()
        await fulfillment(of: [opened], timeout: 1.0)

        let hostingView = NSHostingView(rootView: item.makeView().frame(width: 44, height: 44))
        hostingView.frame = NSRect(x: 0, y: 0, width: 44, height: 44)
        hostingView.layoutSubtreeIfNeeded()
        XCTAssertEqual(hostingView.bounds.size.width, 44)
        hostingView.removeFromSuperview()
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
                && editor.documents.activeDocument?.languageID == "swift"
        }
        XCTAssertTrue(swiftOpened, "pinning main.swift must open it in EditorProviding")
        XCTAssertEqual(editor.documents.activeDocument?.languageID, "swift")

        let snapshot = try await editor.documents.snapshot(documentID: editor.documents.activeDocument!.id)
        XCTAssertTrue(snapshot.text.contains("func greet"))

        project.pinFile(jsonFile)
        XCTAssertTrue(project.openFileURLs.contains(jsonFile.standardizedFileURL))
        let jsonOpened = await waitUntil {
            editor.documents.activeDocument?.uri.standardizedFileURL == jsonFile.standardizedFileURL
                && editor.documents.activeDocument?.languageID == "json"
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

        // Keep the bottom panel collapsed in this offscreen render so unit tests do not
        // mount TerminalMainView and spawn an interactive shell process.
        kernel.resolveProvider((any RootViewProviding).self)?.setContentFooterViewHidden(true)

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
