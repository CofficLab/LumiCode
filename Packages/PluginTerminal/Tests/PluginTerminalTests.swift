import Testing
import KernelCore
import KitTerminalCore
import ProviderActivityBar
import ProviderChatSection
import ProviderContentView
import ProviderPanelBottom
import ProviderRailView
import ProviderRootView
import SwiftUI
import WorkbenchRootView
@testable import TerminalPlugin

@Test func packageLoads() async throws {
    #expect(Bool(true))
}

@MainActor
private func makeBottomPanelKernel() throws -> (KernelCoreContainer, PanelBottomProvider, WorkbenchRootViewProviding) {
    let kernel = KernelCoreContainer()
    let panelBottom = PanelBottomProvider()
    let rootView = WorkbenchRootViewProviding()
    try kernel.registerProvider((any PanelBottomProviding).self, panelBottom)
    try kernel.registerProvider((any RootViewProviding).self, rootView)
    return (kernel, panelBottom, rootView)
}

@MainActor
@Test func defaultPluginIsEnabledByDefaultAndContributesOnlyBottomPanelTab() throws {
    let (kernel, panelBottom, _) = try makeBottomPanelKernel()
    let activityBar = DefaultActivityBarProviding()
    try kernel.registerProvider((any ActivityBarProviding).self, activityBar)
    let content = DefaultContentViewProviding()
    try kernel.registerProvider((any ContentViewProviding).self, content)
    content.setContentView(AnyView(Text("Editor")))
    final class ContentChanges { var count = 0 }
    let changes = ContentChanges()
    let handle = content.addContentViewObserver { _ in changes.count += 1 }
    defer { handle.cancel() }

    let plugin = TerminalPlugin()
    #expect(plugin.id == "com.coffic.lumi.plugin.terminal")
    #expect(plugin.metadata.policy == .enabledByDefault)
    #expect(plugin.metadata.policy.isConfigurable)
    #expect(plugin.metadata.policy.enabledByDefault)
    #expect(!plugin.showsActivityBarEntry)

    try plugin.onBoot(kernel: kernel)
    defer { try? plugin.onShutdown(kernel: kernel) }

    #expect(panelBottom.items.map(\.id) == [plugin.bottomPanelItemID])
    #expect(panelBottom.items.first?.ownerPluginID == plugin.id)
    #expect(panelBottom.activeItemID == plugin.bottomPanelItemID)
    #expect(activityBar.items.isEmpty, "Bottom-panel mode must not touch the activity bar")
    #expect(activityBar.activeItemID == nil)
    #expect(changes.count == 0, "Bottom-panel mode must never replace or clear the editor content view")
}

@MainActor
@Test func enableAfterDisableRestoresBottomPanelTabWithoutDuplicatingIt() async throws {
    let (kernel, panelBottom, _) = try makeBottomPanelKernel()
    let plugin = TerminalPlugin()
    try plugin.onBoot(kernel: kernel)
    defer { try? plugin.onShutdown(kernel: kernel) }

    try await plugin.onDisable(kernel: kernel)
    #expect(panelBottom.items.isEmpty)
    #expect(!panelBottom.hasVisibleItems)

    try await plugin.onEnable(kernel: kernel)
    try await plugin.onEnable(kernel: kernel)
    #expect(panelBottom.items.map(\.id) == [plugin.bottomPanelItemID], "Re-enable must be idempotent")
}

@MainActor
@Test func activityBarModeActivatesWorkspaceAndRestoresOnDeactivate() throws {
    let kernel = KernelCoreContainer()
    let activityBar = DefaultActivityBarProviding()
    let chat = DefaultChatSectionProviding()
    let railView = DefaultRailViewProviding()
    let rootView = WorkbenchRootViewProviding()

    railView.addTabs([
        RailTabItem(id: "test.rail", category: .general, title: "Test", systemImage: "circle") {
            Text("Test")
        },
    ])
    rootView.setRailView(railView.makeRailView())
    rootView.setRailViewVisible(railView.hasVisibleTabs)

    try kernel.registerProvider((any ActivityBarProviding).self, activityBar)
    try kernel.registerProvider((any ChatSectionProviding).self, chat)
    try kernel.registerProvider((any RailViewProviding).self, railView)
    try kernel.registerProvider((any RootViewProviding).self, rootView)

    let plugin = TerminalPlugin(policy: .disabledByDefault, showsActivityBarEntry: true)
    try plugin.onBoot(kernel: kernel)
    defer { try? plugin.onShutdown(kernel: kernel) }

    #expect(activityBar.activeItemID == plugin.activityBarItemID)
    #expect(!chat.isVisible)
    #expect(!rootView.isRailViewVisible)
    #expect(rootView.isContentHeaderViewHidden)

    activityBar.activateItem(id: nil)

    #expect(chat.isVisible)
    #expect(rootView.isRailViewVisible)
    #expect(rootView.isContentHeaderViewHidden == false)
}

@MainActor
@Test func terminalPreservesLeadingTrailingWhitespaceInProjectPath() throws {
    let spaced = "/tmp/lumi-terminal-\(UUID().uuidString) "
    let view = TerminalMainView(projectPath: spaced)
    #expect(view.currentProjectPathForTerminal == spaced)

    #expect(TerminalMainView(projectPath: "   ").currentProjectPathForTerminal == nil)
    #expect(TerminalMainView(projectPath: "").currentProjectPathForTerminal == nil)
    #expect(TerminalMainView(projectPath: nil).currentProjectPathForTerminal == nil)
}

@Suite("Terminal disable lifecycle", .serialized)
@MainActor
struct TerminalDisableLifecycleTests {
    @Test func disableClosesOwnedTerminalSessions() async throws {
        let (kernel, panelBottom, _) = try makeBottomPanelKernel()
        let plugin = TerminalPlugin()
        try plugin.onBoot(kernel: kernel)

        defer {
            TerminalTabsViewModel.shared.closeAllSessions()
            TerminalTabsViewModel.bottomPanel.closeAllSessions()
            try? plugin.onShutdown(kernel: kernel)
        }

        TerminalTabsViewModel.shared.createSession(workingDirectory: nil)
        TerminalTabsViewModel.bottomPanel.createSession(workingDirectory: nil)
        #expect(!TerminalTabsViewModel.shared.sessions.isEmpty)
        #expect(!TerminalTabsViewModel.bottomPanel.sessions.isEmpty)

        try await plugin.onDisable(kernel: kernel)

        #expect(TerminalTabsViewModel.shared.sessions.isEmpty)
        #expect(TerminalTabsViewModel.bottomPanel.sessions.isEmpty)
        #expect(panelBottom.items.isEmpty)
    }
}
