import AppKit
import KernelCore
import LumiFactory
import PluginAbout
import ProviderPluginManaging
import ProviderSettingView
import SwiftUI
import XCTest
@testable import LumiCode

@MainActor
final class AboutPluginWiringTests: XCTestCase {
    private var tempDirectories: [URL] = []

    override func tearDown() async throws {
        for url in tempDirectories {
            try? FileManager.default.removeItem(at: url)
        }
        tempDirectories.removeAll()
        try await super.tearDown()
    }

    private func makeTempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LumiCodeAboutTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        tempDirectories.append(resolved)
        return resolved
    }

    func testAboutPluginIsAssembledEnabledAndRegistersLastEntry() async throws {
        let bootstrapper = KernelBootstrapper(
            manifest: LumiCodeAssembly.makeManifest(dataRootDirectory: makeTempDirectory())
        )
        addTeardownBlock { @MainActor in
            await bootstrapper.shutdown()
        }
        await bootstrapper.boot()
        let kernel = try XCTUnwrap(bootstrapper.kernel, "Kernel failed to boot: \(bootstrapper.state)")

        XCTAssertTrue(kernel.isPluginEnabled(id: LumiCodeAssembly.aboutPluginID))
        XCTAssertEqual(LumiCodeAssembly.aboutPluginID, "com.coffic.lumicode.plugin.about")

        let plugin = try XCTUnwrap(kernel.resolvePlugin(id: LumiCodeAssembly.aboutPluginID) as? AboutPlugin)
        XCTAssertEqual(plugin.policy, .alwaysOn)
        XCTAssertFalse(plugin.policy.isConfigurable)
        XCTAssertEqual(plugin.configuration.officialWebsiteURLString, "https://github.com/CofficLab/LumiCode")
        XCTAssertEqual(plugin.configuration.privacyPolicyURLString, "https://coffic.cn/privacy")
        XCTAssertEqual(plugin.configuration.termsOfServiceURLString, "https://coffic.cn/terms")

        let manager = try XCTUnwrap(kernel.resolveProvider((any PluginManaging).self))
        XCTAssertFalse(manager.configurablePlugins.contains(where: { $0.id == LumiCodeAssembly.aboutPluginID }))

        let settings = try XCTUnwrap(kernel.resolveProvider((any SettingViewProviding).self))
        let entry = try XCTUnwrap(settings.entries.first(where: { $0.id == AboutPlugin.settingsEntryID }))
        XCTAssertEqual(entry.id, "about")
        XCTAssertFalse(entry.title.isEmpty)
        XCTAssertEqual(entry.systemImage, "info.circle")
        XCTAssertEqual(entry.order, 95)
        XCTAssertEqual(settings.entries.last?.id, "about", "About (order 95) sorts after General, Appearance, Plugin Manager, and Projects")
        XCTAssertEqual(settings.entries.first?.id, GeneralSettingsPlugin.settingsEntryID, "General must remain the first and default entry")
        XCTAssertEqual(settings.selectedEntryID, "general")

        let hostingView = NSHostingView(rootView: entry.makeDetailView().frame(width: 720, height: 520))
        hostingView.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        hostingView.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 100_000_000)
        hostingView.layoutSubtreeIfNeeded()

        XCTAssertEqual(hostingView.bounds.size.width, 720)
        XCTAssertEqual(hostingView.bounds.size.height, 520)
        hostingView.removeFromSuperview()
    }

    func testAboutPluginLifecycleAddsAndRemovesOnlyItsOwnEntry() throws {
        let kernel = KernelCoreContainer()
        let settings = DefaultSettingViewProviding()
        try kernel.registerProvider((any SettingViewProviding).self, settings)
        settings.addEntries([
            SettingEntryItem(id: "general", title: "General", systemImage: "gearshape", order: 1) { EmptyView() }
        ])

        let plugin = AboutPlugin(
            id: LumiCodeAssembly.aboutPluginID,
            configuration: AboutConfiguration(officialWebsiteURLString: "https://github.com/CofficLab/LumiCode")
        )
        try plugin.onBoot(kernel: kernel)
        XCTAssertTrue(settings.entries.contains(where: { $0.id == "about" }))
        XCTAssertEqual(plugin.configuration.privacyPolicyURLString, nil)

        try plugin.onShutdown(kernel: kernel)
        XCTAssertFalse(settings.entries.contains(where: { $0.id == "about" }))
        XCTAssertTrue(settings.entries.contains(where: { $0.id == "general" }))

        try plugin.onBoot(kernel: kernel)
        XCTAssertEqual(settings.entries.filter { $0.id == "about" }.count, 1)
    }
}
