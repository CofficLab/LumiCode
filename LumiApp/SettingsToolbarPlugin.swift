import KernelCore
import LumiUI
import ProviderToolbar
import SwiftUI

/// Registers Lumi's settings gear button at the trailing (top-right) end of the workbench toolbar.
@MainActor
final class SettingsToolbarPlugin: SuperPlugin {
    static let toolbarItemID = "settings"
    static let openSettingsNotificationName = Notification.Name("lumi.openSettings")

    let id = "com.coffic.lumicode.plugin.toolbar-settings"
    let order = 200
    let metadata = PluginMetadata(
        id: "com.coffic.lumicode.plugin.toolbar-settings",
        name: "Settings Button",
        description: "Adds a settings button to the top-right of the toolbar that opens the Settings window.",
        category: .system,
        stage: .stable,
        policy: .alwaysOn
    )

    init() {}

    func onBoot(kernel: KernelCoreContainer) throws {
        kernel.resolveProvider((any ToolbarProviding).self)?
            .addToolbarItems([Self.makeSettingsToolbarItem()])
    }

    func onShutdown(kernel: KernelCoreContainer) throws {
        kernel.resolveProvider((any ToolbarProviding).self)?
            .removeToolbarItems(ids: [Self.toolbarItemID])
    }

    static func makeSettingsToolbarItem() -> ProviderToolbar.ToolbarItem {
        ProviderToolbar.ToolbarItem(
            id: toolbarItemID,
            title: "Settings",
            placement: .trailing,
            category: .global,
            order: 300
        ) {
            AppIconButton(systemImage: "gearshape") {
                SettingsToolbarPlugin.postOpenSettings()
            }
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("lumicode.toolbar.settings")
        }
    }

    static func postOpenSettings() {
        NotificationCenter.default.post(name: openSettingsNotificationName, object: nil)
    }
}
