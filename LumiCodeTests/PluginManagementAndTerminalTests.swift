import AppKit
import Foundation
import KernelCore
import LumiFactory
import PluginProjectFileTree
import ProviderActivityBar
import ProviderContentView
import ProviderPanelBottom
import ProviderPluginManaging
import ProviderRailView
import ProviderRootView
import ProviderSettingView
import ProviderToolbar
import SwiftUI
import XCTest
@testable import LumiCode

@MainActor
final class PluginManagementAndTerminalTests: XCTestCase {
    private var tempDirectories: [URL] = []

    override func tearDown() async throws {
        for url in tempDirectories {
            try? FileManager.default.removeItem(at: url)
        }
        tempDirectories.removeAll()
        try await super.tearDown()
    }

    private func makeTempDirectory(_ prefix: String = "LumiCodePluginTests") -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        tempDirectories.append(resolved)
        return resolved
    }

    private func bootKernel(dataRoot: URL? = nil) async throws -> (KernelBootstrapper, KernelCoreContainer) {
        let root = dataRoot ?? makeTempDirectory()
        let bootstrapper = KernelBootstrapper(
            manifest: LumiCodeAssembly.makeManifest(dataRootDirectory: root)
        )
        addTeardownBlock { @MainActor in
            await bootstrapper.shutdown()
        }
        await bootstrapper.boot()
        guard let kernel = bootstrapper.kernel else {
            XCTFail("Kernel failed to boot: \(bootstrapper.state)")
            throw NSError(domain: "PluginManagementAndTerminalTests", code: 1)
        }
        return (bootstrapper, kernel)
    }

    func testTerminalEnabledByDefaultAndBottomPanelVisibleWithoutDisturbingEditorRailOrActivityBar() async throws {
        let (_, kernel) = try await bootKernel()
        let terminalID = LumiCodeAssembly.terminalPluginID

        XCTAssertEqual(terminalID, "com.coffic.lumi.plugin.terminal")
        XCTAssertTrue(kernel.isPluginEnabled(id: terminalID))

        let manager = try XCTUnwrap(kernel.resolveProvider((any PluginManaging).self))
        XCTAssertTrue(manager.isEnabled(id: terminalID))
        XCTAssertTrue(manager.configurablePlugins.contains(where: { $0.id == terminalID }), "Terminal must be user-toggleable in Plugin Manager")
        XCTAssertFalse(manager.configurablePlugins.contains(where: { $0.id == LumiCodeAssembly.pluginManagerPluginID }), "Plugin Manager itself must not be disableable from its own page")
        XCTAssertFalse(manager.configurablePlugins.contains(where: { $0.id == PanelBottomPlugin.pluginID }), "Bottom panel host must not be disableable")

        let panelBottom = try XCTUnwrap(kernel.resolveProvider((any PanelBottomProviding).self))
        XCTAssertTrue(panelBottom.hasVisibleItems)
        let expectedItemID = "\(terminalID).terminal"
        XCTAssertEqual(panelBottom.items.map(\.id), [expectedItemID])
        XCTAssertEqual(panelBottom.items.first?.ownerPluginID, terminalID)
        XCTAssertEqual(panelBottom.activeItemID, expectedItemID)

        let root = try XCTUnwrap(kernel.resolveProvider((any RootViewProviding).self))
        XCTAssertFalse(root.isContentFooterViewHidden)
        XCTAssertNotNil(root.contentFooterView)
        XCTAssertTrue(root.isRailViewVisible)
        XCTAssertNotNil(root.view(for: .rail))

        let rail = try XCTUnwrap(kernel.resolveProvider((any RailViewProviding).self))
        XCTAssertEqual(rail.activeTabID, ProjectFileTreePlugin.railTabID)

        let activityBar = try XCTUnwrap(kernel.resolveProvider((any ActivityBarProviding).self))
        XCTAssertFalse(activityBar.items.contains(where: { $0.id == "\(terminalID).entry" }))
        XCTAssertNil(activityBar.activeItemID)

        let toolbar = try XCTUnwrap(kernel.resolveProvider((any ToolbarProviding).self))
        let toggleItem = try XCTUnwrap(toolbar.visibleToolbarItems.first(where: { $0.id == PanelBottomPlugin.toggleToolbarItemID }))
        XCTAssertEqual(toggleItem.placement, .trailing)
        XCTAssertEqual(toggleItem.category, .global)
        let settingsItem = try XCTUnwrap(toolbar.visibleToolbarItems.first(where: { $0.id == SettingsToolbarPlugin.toolbarItemID }))
        XCTAssertLessThan(toggleItem.order, settingsItem.order, "Terminal toggle sits left of the top-right settings gear")
    }

    func testDisableAndReEnableTerminalViaPluginManagingRestoresPanelWithoutTouchingEditor() async throws {
        let (_, kernel) = try await bootKernel()
        let terminalID = LumiCodeAssembly.terminalPluginID

        let manager = try XCTUnwrap(kernel.resolveProvider((any PluginManaging).self))
        let panelBottom = try XCTUnwrap(kernel.resolveProvider((any PanelBottomProviding).self))
        let root = try XCTUnwrap(kernel.resolveProvider((any RootViewProviding).self))
        let content = try XCTUnwrap(kernel.resolveProvider((any ContentViewProviding).self))

        final class ContentChanges { var count = 0 }
        let changes = ContentChanges()
        let contentHandle = content.addContentViewObserver { _ in changes.count += 1 }
        defer { contentHandle.cancel() }

        let disableResult = await manager.disablePlugin(id: terminalID)
        XCTAssertTrue(disableResult, "disablePlugin failed: \(String(describing: manager.lastErrorDescription))")
        XCTAssertFalse(manager.isEnabled(id: terminalID))
        XCTAssertFalse(kernel.isPluginEnabled(id: terminalID))
        XCTAssertFalse(panelBottom.hasVisibleItems)
        XCTAssertNil(root.contentFooterView)
        XCTAssertTrue(root.isContentFooterViewHidden)

        let enableResult = await manager.enablePlugin(id: terminalID)
        XCTAssertTrue(enableResult, "enablePlugin failed: \(String(describing: manager.lastErrorDescription))")
        XCTAssertTrue(manager.isEnabled(id: terminalID))
        XCTAssertEqual(panelBottom.items.map(\.id), ["\(terminalID).terminal"])
        XCTAssertNotNil(root.contentFooterView)
        XCTAssertFalse(root.isContentFooterViewHidden)

        XCTAssertEqual(changes.count, 0, "Disabling or re-enabling Terminal must never clear or replace the editor content view")
    }

    func testDisabledTerminalStatePersistsAcrossKernelRebootAndCanBeReEnabled() async throws {
        let dataRoot = makeTempDirectory("LumiCodeTerminalPersistence")
        let terminalID = LumiCodeAssembly.terminalPluginID

        let (bootstrapper1, kernel1) = try await bootKernel(dataRoot: dataRoot)
        let manager1 = try XCTUnwrap(kernel1.resolveProvider((any PluginManaging).self))
        XCTAssertTrue(manager1.isEnabled(id: terminalID))
        let disabled = await manager1.disablePlugin(id: terminalID)
        XCTAssertTrue(disabled)
        await bootstrapper1.shutdown()

        let (_, kernel2) = try await bootKernel(dataRoot: dataRoot)
        XCTAssertFalse(kernel2.isPluginEnabled(id: terminalID), "User's disabled choice must survive an app restart")
        let manager2 = try XCTUnwrap(kernel2.resolveProvider((any PluginManaging).self))
        XCTAssertFalse(manager2.isEnabled(id: terminalID))

        let panelBottom2 = try XCTUnwrap(kernel2.resolveProvider((any PanelBottomProviding).self))
        XCTAssertFalse(panelBottom2.hasVisibleItems, "Skipped-at-boot Terminal must not register a bottom panel item")
        let root2 = try XCTUnwrap(kernel2.resolveProvider((any RootViewProviding).self))
        XCTAssertNil(root2.contentFooterView)
        XCTAssertTrue(root2.isContentFooterViewHidden)

        let settings2 = try XCTUnwrap(kernel2.resolveProvider((any SettingViewProviding).self))
        XCTAssertTrue(settings2.entries.contains(where: { $0.id == "plugin-manager" }), "Plugin Manager page remains available while Terminal is disabled")

        let reenabled = await manager2.enablePlugin(id: terminalID)
        XCTAssertTrue(reenabled, "Re-enabling a plugin skipped at boot must run full onBoot")
        XCTAssertTrue(manager2.isEnabled(id: terminalID))
        XCTAssertEqual(panelBottom2.items.map(\.id), ["\(terminalID).terminal"])
        XCTAssertNotNil(root2.contentFooterView)
        XCTAssertFalse(root2.isContentFooterViewHidden)
    }

    func testBottomPanelToolbarToggleCollapsesExpandsAndReEnablesDisabledTerminal() async throws {
        let (_, kernel) = try await bootKernel()
        let terminalID = LumiCodeAssembly.terminalPluginID

        let panelBottomPlugin = try XCTUnwrap(kernel.resolvePlugin(id: PanelBottomPlugin.pluginID) as? PanelBottomPlugin)
        let manager = try XCTUnwrap(kernel.resolveProvider((any PluginManaging).self))
        let panelBottom = try XCTUnwrap(kernel.resolveProvider((any PanelBottomProviding).self))
        let root = try XCTUnwrap(kernel.resolveProvider((any RootViewProviding).self))
        let toolbar = try XCTUnwrap(kernel.resolveProvider((any ToolbarProviding).self))

        let toggleItem = try XCTUnwrap(toolbar.visibleToolbarItems.first(where: { $0.id == PanelBottomPlugin.toggleToolbarItemID }))
        let hostingView = NSHostingView(rootView: toggleItem.makeView().frame(width: 44, height: 44))
        hostingView.frame = NSRect(x: 0, y: 0, width: 44, height: 44)
        hostingView.layoutSubtreeIfNeeded()
        XCTAssertEqual(hostingView.bounds.size.width, 44)
        hostingView.removeFromSuperview()

        XCTAssertFalse(root.isContentFooterViewHidden)
        await panelBottomPlugin.toggleFooter()
        XCTAssertTrue(root.isContentFooterViewHidden, "Toolbar toggle must collapse the bottom panel")
        XCTAssertTrue(panelBottomPlugin.isFooterCollapsedByUser)
        XCTAssertTrue(manager.isEnabled(id: terminalID), "Collapsing the panel must not disable the plugin")
        XCTAssertTrue(panelBottom.hasVisibleItems)

        await panelBottomPlugin.toggleFooter()
        XCTAssertFalse(root.isContentFooterViewHidden, "Toolbar toggle must expand the bottom panel again")
        XCTAssertFalse(panelBottomPlugin.isFooterCollapsedByUser)

        let disabled = await manager.disablePlugin(id: terminalID)
        XCTAssertTrue(disabled)
        XCTAssertTrue(root.isContentFooterViewHidden)

        await panelBottomPlugin.toggleFooter()
        XCTAssertTrue(manager.isEnabled(id: terminalID), "Clicking the toolbar terminal button while Terminal plugin is disabled re-enables it")
        XCTAssertTrue(panelBottom.hasVisibleItems)
        XCTAssertFalse(root.isContentFooterViewHidden)
    }

    func testPanelBottomViewRendersOffscreenWithDummyItemAndCollapseCallback() async throws {
        let provider = PanelBottomProvider()
        provider.addItems([
            PanelBottomItem(
                id: "test.terminal",
                title: "Terminal",
                systemImage: "terminal",
                order: 1,
                ownerPluginID: "test"
            ) { AnyView(Text("Dummy content")) }
        ])

        final class CollapseCounter { var count = 0 }
        let counter = CollapseCounter()
        let view = PanelBottomView(provider: provider, onCollapse: { counter.count += 1 })

        let hostingView = NSHostingView(rootView: view.frame(width: 600, height: 240))
        hostingView.frame = NSRect(x: 0, y: 0, width: 600, height: 240)
        hostingView.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 100_000_000)
        hostingView.layoutSubtreeIfNeeded()

        XCTAssertEqual(hostingView.bounds.size.width, 600)
        XCTAssertEqual(hostingView.bounds.size.height, 240)
        XCTAssertEqual(provider.activeItemID, "test.terminal")
        hostingView.removeFromSuperview()
    }
}
