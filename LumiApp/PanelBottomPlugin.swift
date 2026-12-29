import KernelCore
import LumiUI
import ProviderPanelBottom
import ProviderPluginManaging
import ProviderRootView
import ProviderStorage
import ProviderToolbar
import SwiftUI

/// Hosts the bottom panel (`contentFooterView`) and its visibility lifecycle.
///
/// Installs the tab container whenever plugins contribute panel items and
/// uninstalls it when the last item is withdrawn. Users can collapse the panel
/// from its header chevron or toggle it from the top-right toolbar terminal
/// button; clicking the toolbar button while the Terminal plugin is disabled
/// re-enables the plugin.
@MainActor
final class PanelBottomPlugin: SuperPlugin {
    static let pluginID = "com.coffic.lumi.plugin.panel-bottom"
    static let terminalPluginID = "com.coffic.lumi.plugin.terminal"
    static let toggleToolbarItemID = "panel-bottom-toggle"

    let id = PanelBottomPlugin.pluginID
    let order = 12
    let metadata = PluginMetadata(
        id: PanelBottomPlugin.pluginID,
        name: "Bottom Panel",
        description: "Tabbed bottom panel hosting terminal and other footer entries.",
        category: .core,
        stage: .stable,
        policy: .alwaysOn
    )

    private(set) var isFooterCollapsedByUser = false
    private(set) var isContainerInstalled = false

    private var provider: PanelBottomProvider?
    private var rootView: (any RootViewProviding)?
    private var pluginManaging: (any PluginManaging)?
    private var observationHandle: (any PanelBottomObserverHandle)?

    init() {}

    func onBoot(kernel: KernelCoreContainer) throws {
        rootView = kernel.resolveProvider((any RootViewProviding).self)
        pluginManaging = kernel.resolveProvider((any PluginManaging).self)

        let store = kernel.resolveProvider((any StorageProviding).self)
            .map { PanelBottomStateStore(directory: $0.pluginDataDirectory(for: id)) }

        if kernel.isProviderRegistered((any PanelBottomProviding).self),
           let existing = kernel.resolveProvider((any PanelBottomProviding).self) as? PanelBottomProvider {
            provider = existing
        } else {
            kernel.unregisterProvider((any PanelBottomProviding).self)
            let provider = PanelBottomProvider(
                loadActiveItemID: { store?.loadActiveItemID() },
                saveActiveItemID: { store?.saveActiveItemID($0) }
            )
            try kernel.registerHostProvider((any PanelBottomProviding).self, provider)
            self.provider = provider
        }

        observationHandle?.cancel()
        observationHandle = provider?.addPanelBottomObserver { [weak self] event in
            guard case .itemsChanged = event else { return }
            self?.syncFooterContainer()
        }

        kernel.resolveProvider((any ToolbarProviding).self)?
            .addToolbarItems([Self.makeToggleToolbarItem(plugin: self)])

        syncFooterContainer()
    }

    func onShutdown(kernel: KernelCoreContainer) throws {
        observationHandle?.cancel()
        observationHandle = nil
        uninstallFooterContainer()
        kernel.resolveProvider((any ToolbarProviding).self)?
            .removeToolbarItems(ids: [Self.toggleToolbarItemID])
        provider = nil
        rootView = nil
        pluginManaging = nil
        isFooterCollapsedByUser = false
    }

    func syncFooterContainer() {
        guard let provider, let rootView else { return }
        guard provider.hasVisibleItems else {
            uninstallFooterContainer()
            return
        }

        if !isContainerInstalled {
            let provider = provider
            rootView.setContentFooterView(
                AnyView(
                    PanelBottomView(provider: provider, onCollapse: { [weak self] in
                        self?.collapseFooter()
                    })
                )
            )
            isContainerInstalled = true
        }

        if !isFooterCollapsedByUser {
            rootView.setContentFooterViewHidden(false)
        }
    }

    func collapseFooter() {
        isFooterCollapsedByUser = true
        rootView?.setContentFooterViewHidden(true)
    }

    func toggleFooter() async {
        guard let provider, let rootView else { return }
        if provider.hasVisibleItems {
            if rootView.isContentFooterViewHidden {
                isFooterCollapsedByUser = false
                syncFooterContainer()
            } else {
                collapseFooter()
            }
        } else {
            isFooterCollapsedByUser = false
            guard let pluginManaging else { return }
            _ = await pluginManaging.enablePlugin(id: Self.terminalPluginID)
            syncFooterContainer()
        }
    }

    static func makeToggleToolbarItem(plugin: PanelBottomPlugin) -> ProviderToolbar.ToolbarItem {
        ProviderToolbar.ToolbarItem(
            id: toggleToolbarItemID,
            title: "Terminal",
            placement: .trailing,
            category: .global,
            ownerPluginID: plugin.id,
            order: 290
        ) {
            AppIconButton(systemImage: "terminal") { [weak plugin] in
                Task { @MainActor in
                    await plugin?.toggleFooter()
                }
            }
            .accessibilityLabel("Toggle Terminal")
            .accessibilityIdentifier("lumicode.toolbar.terminal")
        }
    }

    private func uninstallFooterContainer() {
        rootView?.setContentFooterView(nil)
        rootView?.setContentFooterViewHidden(true)
        isContainerInstalled = false
    }
}

@MainActor
private final class PanelBottomStateStore {
    private let fileURL: URL

    init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent("active-item.json", isDirectory: false)
    }

    func loadActiveItemID() -> String? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(String.self, from: data)
    }

    func saveActiveItemID(_ id: String?) {
        guard let id else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        guard let data = try? JSONEncoder().encode(id) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
