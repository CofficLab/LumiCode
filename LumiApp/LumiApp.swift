import AppKit
import KernelCore
import LumiFactory
import PluginCodeEditor
import PluginCodeEditorHost
import PluginCodeEditorLanguages
import PluginProjectFileTree
import PluginProjectFiles
import PluginProjects
import ProviderContentView
import ProviderProject
import ProviderRailView
import ProviderRootView
import SwiftUI
import WorkbenchRootView

@main
@MainActor
struct LumiCodeApp: App {
    @NSApplicationDelegateAdaptor(HostAppDelegate.self) private var appDelegate
    @StateObject private var bootstrapper: KernelBootstrapper

    init() {
        let manifest = LumiCodeAssembly.isRunningUnitTests
            ? LumiCodeAssembly.makeUnitTestHostManifest()
            : LumiCodeAssembly.makeManifest()
        _bootstrapper = StateObject(
            wrappedValue: HostAppEntry.makeBootstrapper(manifest: manifest)
        )
    }

    var body: some Scene {
        HostMacScenes(bootstrapper: bootstrapper)
            .commands {
                LumiCodeCommands(bootstrapper: bootstrapper)
            }
    }
}

struct LumiCodeCommands: Commands {
    @ObservedObject var bootstrapper: KernelBootstrapper

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open Folder…") {
                LumiCodeFolderOpener.promptOpenFolder(kernel: bootstrapper.kernel)
            }
            .keyboardShortcut("o", modifiers: .command)
            .accessibilityIdentifier("lumicode.menu.open-folder")
        }
    }
}

@MainActor
enum LumiCodeFolderOpener {
    static func promptOpenFolder(kernel: KernelCoreContainer?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Open"
        panel.message = "Choose a folder to open in LumiCode"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            try? await kernel?.resolveProvider((any ProjectProviding).self)?
                .openProject(at: url.path, reason: .userSelected)
        }
    }
}

@MainActor
enum LumiCodeAssembly {
    static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    static func makeUnitTestHostManifest() -> HostManifest {
        let dataRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("LumiCodeUnitTestHost-\(UUID().uuidString)", isDirectory: true)
        return Factory.app("LumiCode")
            .storage { storage in
                storage.dataRootDirectoryOverride = { dataRoot }
            }
            .features { features in
                features.opensMainWindowOnLaunch = false
                features.suppressesMainWindowOnLaunch = true
                features.reopensMainWindowOnActivate = false
            }
            .build()
    }

    static let pluginIDs: [String] = [
        "com.coffic.lumi.plugin.editor-host",
        "com.coffic.lumi.plugin.editor-languages",
        "com.coffic.lumi.plugin.projects",
        "com.coffic.lumi.plugin.project-file-tree",
        "com.coffic.lumi.plugin.project-files",
        "com.coffic.lumi.plugin.code-editor",
    ]

    static func makeManifest(dataRootDirectory: URL? = nil) -> HostManifest {
        Factory.app("LumiCode")
            .identity { identity in
                identity.mainWindowDefaultSize = CGSize(width: 1280, height: 820)
                identity.mainWindowMinimumSize = CGSize(width: 720, height: 480)
            }
            .storage { storage in
                if let dataRootDirectory {
                    storage.dataRootDirectoryOverride = { dataRootDirectory }
                }
            }
            .workbenchLayout(
                WorkbenchLayoutConfiguration(
                    showsToolbar: false,
                    showsWelcomePlaceholder: false,
                    usesThemeBackground: true,
                    usesMystiqueBackground: false
                )
            )
            .addRail()
            .addContent()
            .plugins {
                [
                    CodeEditorHostPlugin(),
                    CodeEditorLanguagesPlugin(),
                    ProjectsPlugin(),
                    ProjectFileTreePlugin(),
                    ProjectFilesPlugin(),
                    CodeEditorPlugin(),
                ]
            }
            .onRegisterProviders { kernel in
                if kernel.resolveProvider((any ProjectProviding).self) == nil {
                    try kernel.registerProvider((any ProjectProviding).self, DefaultProjectProvider())
                }
            }
            .onWire { kernel in
                kernel.resolveProvider((any RailViewProviding).self)?
                    .activateTab(id: ProjectFileTreePlugin.railTabID)
                kernel.resolveProvider((any RootViewProviding).self)?
                    .setContentFooterViewHidden(true)
            }
            .mainView { kernel in
                HostMainView.shell(kernel: kernel)
            }
            .loadingBrandOverlay { AnyView(LumiCodeLoadingBrandMark()) }
            .features { features in
                features.showsSettingsToolbarButton = false
                features.openExternalPath = { kernel, url in
                    LumiCodeExternalPaths.open(url, kernel: kernel)
                }
                features.appliesWindowContentIdentifiers = false
            }
            .build()
    }
}
