import AppKit
import KernelCore
import LumiFactory
import LumiThemePack
import PluginAbout
import PluginCodeEditor
import PluginCodeEditorHost
import PluginCodeEditorLanguages
import PluginDatabasePreview
import PluginEditorPreview
import PluginIconCatppuccin
import PluginIconMaterial
import PluginIconSeti
import PluginIconTabler
import PluginPluginManager
import PluginProjectFileTree
import PluginProjectFiles
import PluginProjects
import PluginSettingGeneral
import PluginSettingView
import PluginThemePack
import ProviderContentView
import ProviderProject
import ProviderRailView
import ProviderRootView
import ProviderSettingView
import ProviderTheme
import SwiftUI
import TerminalPlugin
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
        "com.coffic.lumi.plugin.panel-bottom",
        "com.coffic.lumi.plugin.editor-host",
        "com.coffic.lumi.plugin.editor-languages",
        "com.coffic.lumi.plugin.projects",
        "com.coffic.lumi.plugin.project-file-tree",
        "com.coffic.lumi.plugin.project-files",
        "com.coffic.lumi.plugin.code-editor",
        "com.coffic.lumi.plugin.editor-preview",
        "com.coffic.lumi.plugin.database-preview",
        "com.coffic.lumicode.plugin.setting-view",
        "com.coffic.lumi.plugin.setting-view-host",
        "com.coffic.lumicode.plugin.setting-general",
        "com.coffic.lumicode.plugin.theme-pack",
        "com.coffic.lumicode.plugin.toolbar-settings",
        "com.coffic.lumicode.plugin.plugin-manager",
        "com.coffic.lumi.plugin.terminal",
        "com.coffic.lumicode.plugin.about",
        "com.coffic.lumi.plugin.icon-material",
        "com.coffic.lumi.plugin.icon-catppuccin",
        "com.coffic.lumi.plugin.icon-seti",
        "com.coffic.lumi.plugin.icon-tabler",
    ]

    static let pluginManagerPluginID = "com.coffic.lumicode.plugin.plugin-manager"
    static let terminalPluginID = "com.coffic.lumi.plugin.terminal"
    static let editorPreviewPluginID = "com.coffic.lumi.plugin.editor-preview"
    static let databasePreviewPluginID = "com.coffic.lumi.plugin.database-preview"
    static let aboutPluginID = "com.coffic.lumicode.plugin.about"
    static let iconMaterialPluginID = "com.coffic.lumi.plugin.icon-material"
    static let iconCatppuccinPluginID = "com.coffic.lumi.plugin.icon-catppuccin"
    static let iconSetiPluginID = "com.coffic.lumi.plugin.icon-seti"
    static let iconTablerPluginID = "com.coffic.lumi.plugin.icon-tabler"

    static let catalogThemeIDs: [String] = LumiThemeCatalog.all.map(\.id)

    static func makeManifest(dataRootDirectory: URL? = nil) -> HostManifest {
        Factory.app("LumiCode")
            .identity { identity in
                identity.mainWindowDefaultSize = CGSize(width: 1280, height: 820)
                identity.mainWindowMinimumSize = CGSize(width: 720, height: 480)
                identity.settingsWindowDefaultSize = CGSize(width: 960, height: 560)
            }
            .storage { storage in
                if let dataRootDirectory {
                    storage.dataRootDirectoryOverride = { dataRootDirectory }
                }
            }
            .theme { theme in
                theme.catalogThemeIDs = catalogThemeIDs
                theme.storageDirectoryName = "ThemeManager"
            }
            .workbenchLayout(
                WorkbenchLayoutConfiguration(
                    showsToolbar: true,
                    showsWelcomePlaceholder: false,
                    usesThemeBackground: true,
                    usesMystiqueBackground: false
                )
            )
            .addToolbar()
            .addRail()
            .addContent()
            .plugins {
                [
                    PanelBottomPlugin(),
                    CodeEditorHostPlugin(),
                    CodeEditorLanguagesPlugin(),
                    ProjectsPlugin(),
                    ProjectFileTreePlugin(),
                    ProjectFilesPlugin(),
                    CodeEditorPlugin(),
                    EditorPreviewPlugin(),
                    DatabasePreviewPlugin(),
                    PluginSettingView(id: "com.coffic.lumicode.plugin.setting-view"),
                    SettingViewHostPlugin(),
                    SettingGeneralPlugin(configuration: LumiCodeGeneralSettings.configuration),
                    ThemePackPlugin(id: "com.coffic.lumicode.plugin.theme-pack"),
                    SettingsToolbarPlugin(),
                    PluginPluginManager(id: pluginManagerPluginID, entryVisibility: .always),
                    TerminalPlugin(),
                    AboutPlugin(
                        id: aboutPluginID,
                        configuration: AboutConfiguration(
                            officialWebsiteURLString: "https://github.com/CofficLab/LumiCode",
                            privacyPolicyURLString: "https://coffic.cn/privacy",
                            termsOfServiceURLString: "https://coffic.cn/terms"
                        )
                    ),
                    IconMaterialPlugin(),
                    IconCatppuccinPlugin(),
                    IconSetiPlugin(),
                    IconTablerPlugin(),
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
                AppUpdateController.shared.start()
                GeneralSettingsUpdateBridge.shared.install(kernel: kernel)
            }
            .mainView { kernel in
                HostMainView.shell(kernel: kernel)
            }
            .loadingBrandOverlay { AnyView(LumiCodeLoadingBrandMark()) }
            .features { features in
                features.showsSettingsToolbarButton = false
                features.checkForUpdates = {
                    AppUpdateController.shared.checkForUpdates()
                }
                features.openExternalPath = { kernel, url in
                    LumiCodeExternalPaths.open(url, kernel: kernel)
                }
                features.appliesWindowContentIdentifiers = false
            }
            .build()
    }
}
