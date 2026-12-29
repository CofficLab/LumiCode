import Combine
import KernelCore
import LumiUI
import ProviderActivityBar
import ProviderChatSection
import ProviderContentView
import ProviderDocsView
import ProviderPanelBottom
import ProviderProject
import ProviderRailView
import ProviderToolbar
import ProviderRootView
import SwiftUI
import KitTerminalCore
import LumiLoggingKit
import os

/// Terminal plugin entry point.
///
/// By default it contributes a single bottom-panel tab and leaves the host's
/// activity bar, rail, chat section, toolbar, and main content view untouched.
/// Hosts that want a full-screen activity-bar terminal workspace can opt in with
/// `showsActivityBarEntry: true`.
@MainActor
public final class TerminalPlugin: SuperPlugin, SuperLog {
    nonisolated static let logger = Logger(subsystem: "com.coffic.lumi.plugin.terminal", category: "Terminal")

    public static let defaultPluginID = "com.coffic.lumi.plugin.terminal"

    public let id: String
    public let order = 279
    public let policy: PluginEnablePolicy
    public let showsActivityBarEntry: Bool
    public let metadata: PluginMetadata

    /// Bottom panel item ID contributed by the default terminal plugin.
    public static var defaultBottomPanelItemID: String { "\(defaultPluginID).terminal" }

    public var bottomPanelItemID: String { "\(id).terminal" }
    public var activityBarItemID: String { "\(id).entry" }

    private let projectObserver = TerminalV2ProjectObserver(project: nil)
    private var panelBottom: (any PanelBottomProviding)?

    public init(
        policy: PluginEnablePolicy = .enabledByDefault,
        showsActivityBarEntry: Bool = false
    ) {
        self.id = Self.defaultPluginID
        self.policy = policy
        self.showsActivityBarEntry = showsActivityBarEntry
        self.metadata = PluginMetadata(
            id: Self.defaultPluginID,
            name: pluginLocalization.string("Terminal"),
            description: pluginLocalization.string("Integrated terminal sessions for the current project."),
            category: .editor,
            stage: .preview,
            policy: policy
        )
    }

    public func onRegister(kernel: KernelCoreContainer) throws {
        if let docs = kernel.resolveProvider((any DocsViewProviding).self) {
            docs.addAbout(DocsEntry(id: id, name: metadata.name) { TerminalAboutView() })
            docs.addManual(DocsEntry(id: id, name: metadata.name) { TerminalManualView() })
        }
    }

    public func onBoot(kernel: KernelCoreContainer) throws {
        TerminalPluginBridge.editorThemeIdProvider = {
            LumiUIThemeRegistry.shared.resolvedEditorThemeId(
                colorScheme: SystemAppearanceResolver.effectiveColorScheme
            ) ?? "xcode-dark"
        }

        projectObserver.bind(project: kernel.resolveProvider((any ProjectProviding).self))
        kernel.resolveProvider((any RootViewProviding).self)?.activateContentFooterHeightProfile(
            ownerID: id,
            recommended: .standard,
            store: nil
        )

        if showsActivityBarEntry {
            registerActivityBarItem(kernel: kernel)
        }
        registerPanelBottomTab(kernel: kernel)
    }

    /// Re-registers contributions when re-enabled after a runtime disable.
    /// Plugins skipped at startup run `onBoot` instead.
    public func onEnable(kernel: KernelCoreContainer) async throws {
        projectObserver.bind(project: kernel.resolveProvider((any ProjectProviding).self))
        if showsActivityBarEntry {
            registerActivityBarItem(kernel: kernel)
        }
        registerPanelBottomTab(kernel: kernel)
    }

    /// Withdraws bottom-panel/activity-bar entries and terminates owned shells.
    public func onDisable(kernel: KernelCoreContainer) async throws {
        TerminalTabsViewModel.shared.closeAllSessions()
        TerminalTabsViewModel.bottomPanel.closeAllSessions()
        panelBottom?.removeItems(ownerPluginID: id)
        panelBottom = nil
        if showsActivityBarEntry {
            removeActivityBarEntry(kernel: kernel, clearContentWhenInactive: true)
        }
    }

    public func onShutdown(kernel: KernelCoreContainer) throws {
        projectObserver.cancel()
        TerminalTabsViewModel.shared.closeAllSessions()
        TerminalTabsViewModel.bottomPanel.closeAllSessions()
        panelBottom?.removeItems(ownerPluginID: id)
        panelBottom = nil
        kernel.resolveProvider((any RootViewProviding).self)?
            .deactivateContentFooterHeightProfile(ownerID: id)
        if showsActivityBarEntry {
            removeActivityBarEntry(kernel: kernel, clearContentWhenInactive: true)
        }
    }

    public func onUnregister(kernel: KernelCoreContainer) throws {
        kernel.resolveProvider((any DocsViewProviding).self)?.removeEntries(id: id)
    }

    // MARK: - Private

    private func registerPanelBottomTab(kernel: KernelCoreContainer) {
        guard kernel.isProviderRegistered((any PanelBottomProviding).self),
              let panelBottom = kernel.resolveProvider((any PanelBottomProviding).self) else {
            return
        }
        let observer = projectObserver
        self.panelBottom = panelBottom
        panelBottom.addItems([
            PanelBottomItem(
                id: bottomPanelItemID,
                title: pluginLocalization.string("Terminal"),
                systemImage: "terminal",
                order: order,
                ownerPluginID: id
            ) { AnyView(TerminalBottomPanelView(observer: observer)) }
        ])
    }

    private func registerActivityBarItem(kernel: KernelCoreContainer) {
        guard let activityBar = kernel.resolveProvider((any ActivityBarProviding).self) else { return }
        let itemID = activityBarItemID
        guard !activityBar.items.contains(where: { $0.id == itemID }) else { return }

        let content = kernel.resolveProvider((any ContentViewProviding).self)
        let chat = kernel.resolveProvider((any ChatSectionProviding).self)
        let railView = kernel.resolveProvider((any RailViewProviding).self)
        let rootView = kernel.resolveProvider((any RootViewProviding).self)
        let toolbar = kernel.resolveProvider((any ToolbarProviding).self)
        let terminalProjectObserver = projectObserver

        activityBar.addItems([
            ActivityBarItem(
                id: itemID,
                title: metadata.name,
                systemImage: "terminal",
                order: order,
                ownerPluginID: id,
                preservesContentFooter: false
            ) { state in
                if state == .activated {
                    toolbar?.setVisibleCategories([.global, .project])
                    chat?.setVisible(false)
                    rootView?.setRailView(nil)
                    rootView?.setContentHeaderViewHidden(true)
                    content?.setContentView(AnyView(TerminalMainWorkspaceView(observer: terminalProjectObserver)))
                    rootView?.setContentFooterViewHidden(true)
                } else {
                    toolbar?.setVisibleCategories(Set(ToolbarItemCategory.allCases))
                    chat?.setVisible(true)
                    rootView?.setRailView(railView?.makeRailView())
                    rootView?.setRailViewVisible(railView?.hasVisibleTabs ?? false)
                    rootView?.setContentHeaderViewHidden(false)
                }
            },
        ])
    }

    private func removeActivityBarEntry(kernel: KernelCoreContainer, clearContentWhenInactive: Bool) {
        let activityBar = kernel.resolveProvider((any ActivityBarProviding).self)
        let wasActive = activityBar?.activeItemID == activityBarItemID
        activityBar?.removeItems(ids: [activityBarItemID])
        let rootView = kernel.resolveProvider((any RootViewProviding).self)
        if wasActive {
            kernel.resolveProvider((any ChatSectionProviding).self)?.setVisible(true)
            let railView = kernel.resolveProvider((any RailViewProviding).self)
            rootView?.setRailView(railView?.makeRailView())
            rootView?.setRailViewVisible(railView?.hasVisibleTabs ?? false)
            rootView?.setContentHeaderViewHidden(false)
        }
        if clearContentWhenInactive, activityBar == nil || activityBar?.activeItemID == nil {
            kernel.resolveProvider((any ContentViewProviding).self)?.setContentView(nil)
        }
    }
}

@MainActor
private struct TerminalMainWorkspaceView: View {
    @ObservedObject private var observer: TerminalV2ProjectObserver

    init(observer: TerminalV2ProjectObserver) {
        self._observer = ObservedObject(wrappedValue: observer)
    }

    var body: some View {
        TerminalMainView(projectPath: observer.currentPath)
    }
}

@MainActor
private struct TerminalBottomPanelView: View {
    @ObservedObject private var observer: TerminalV2ProjectObserver

    init(observer: TerminalV2ProjectObserver) {
        self._observer = ObservedObject(wrappedValue: observer)
    }

    var body: some View {
        TerminalMainView(projectPath: observer.currentPath, viewModel: .bottomPanel)
    }
}
