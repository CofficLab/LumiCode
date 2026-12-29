import Foundation
import KernelCore
import PluginSettingGeneral
import ProviderAppUpdate
import ProviderUninstall

enum LumiCodeGeneralSettings {
    static let pluginID = "com.coffic.lumicode.plugin.setting-general"
    static let entryID = "general"

    static let configuration = SettingGeneralConfiguration(
        pluginID: pluginID,
        loggerSubsystem: pluginID,
        applicationName: "LumiCode",
        description: "Registers the General settings entry with app info and Stable software updates.",
        openSettingsNotificationName: "lumi.openSettings",
        uninstallBranding: UninstallBranding(
            applicationName: "LumiCode",
            willUninstallNotificationName: UninstallBranding.notificationName(forBrandIdentifier: "LumiCode"),
            confirmationPhrase: "Uninstall LumiCode",
            applicationDataDisplayName: "LumiCode Data",
            applicationDisplayName: "LumiCode App",
            whitelistDescriptionName: "LumiCode",
            bundleIdentifierPrefix: "com.coffic.lumicode",
            legacyBundleIdentifier: "com.coffic.LumiCode",
            appGroupIdentifiers: [],
            debugAppGroupIdentifiers: [],
            legacyApplicationSupportDirectories: [],
            keychainServices: [],
            debugKeychainServices: []
        ),
        showsUpdateChannelSection: true,
        showsCLIInstallSection: false,
        alwaysShowManualsSection: false,
        showsDiagnosticsSection: false,
        showsUninstallSection: false,
        registersOpenSettingsCommand: false
    )
}

@MainActor
final class StableOnlyUpdateChannelProvider: AppUpdateChannelProviding {
    var channel: AppUpdateChannel { .stable }

    func setChannel(_ channel: AppUpdateChannel) {}
}

@MainActor
final class GeneralSettingsUpdateBridge {
    static let shared = GeneralSettingsUpdateBridge()

    static let checkForUpdatesNotification = Notification.Name("checkForUpdates")

    private let controller: AppUpdateController
    private let channelProvider = StableOnlyUpdateChannelProvider()
    private var observer: NSObjectProtocol?

    init(controller: AppUpdateController = .shared) {
        self.controller = controller
    }

    func install(kernel: KernelCoreContainer) {
        if kernel.resolveProvider((any AppUpdateChannelProviding).self) == nil {
            try? kernel.registerHostProvider((any AppUpdateChannelProviding).self, channelProvider)
        }

        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: Self.checkForUpdatesNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.controller.checkForUpdates()
            }
        }
    }
}
