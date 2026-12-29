import KernelCore
import ProviderSettingView
import SwiftUI

@MainActor
final class GeneralSettingsPlugin: SuperPlugin {
    static let settingsEntryID = "general"

    let id = "com.coffic.lumicode.plugin.setting-general"
    let order = 6
    let metadata = PluginMetadata(
        id: "com.coffic.lumicode.plugin.setting-general",
        name: "General Settings",
        description: "Adds the General settings page with Stable software updates.",
        category: .system,
        stage: .stable,
        policy: .alwaysOn
    )

    init() {}

    func onBoot(kernel: KernelCoreContainer) throws {
        kernel.resolveProvider((any SettingViewProviding).self)?
            .addEntries([
                SettingEntryItem(
                    id: Self.settingsEntryID,
                    title: "General",
                    systemImage: "gearshape",
                    order: 1
                ) {
                    GeneralSettingsView()
                },
            ])
    }

    func onShutdown(kernel: KernelCoreContainer) throws {
        kernel.resolveProvider((any SettingViewProviding).self)?
            .removeEntries(ids: [Self.settingsEntryID])
    }
}
