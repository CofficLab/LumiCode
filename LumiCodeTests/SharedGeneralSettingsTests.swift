import AppKit
import KernelCore
import LumiFactory
import PluginSettingGeneral
import ProviderAppUpdate
import ProviderPluginManaging
import ProviderSettingView
import SwiftUI
import XCTest
@testable import LumiCode

@MainActor
final class SharedGeneralSettingsTests: XCTestCase {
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
            .appendingPathComponent("LumiCodeGeneralTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        tempDirectories.append(resolved)
        return resolved
    }

    func testSharedGeneralPluginConfigurationMatchesLumiCodeCapabilities() {
        let config = LumiCodeGeneralSettings.configuration
        XCTAssertEqual(config.pluginID, "com.coffic.lumicode.plugin.setting-general")
        XCTAssertEqual(config.applicationName, "LumiCode")
        XCTAssertTrue(config.showsUpdateChannelSection)
        XCTAssertFalse(config.showsCLIInstallSection)
        XCTAssertFalse(config.alwaysShowManualsSection)
        XCTAssertFalse(config.showsDiagnosticsSection)
        XCTAssertFalse(config.showsUninstallSection)
        XCTAssertFalse(config.registersOpenSettingsCommand, "LumiFactory HostCommands already registers ⌘,")
        XCTAssertNil(config.websiteURLString)
        XCTAssertNil(config.privacyPolicyURLString)
        XCTAssertNil(config.termsOfServiceURLString)

        let plugins = LumiCodeAssembly.makeManifest(dataRootDirectory: makeTempDirectory()).makePlugins()
        let generalPlugins = plugins.filter { $0.id == config.pluginID }
        XCTAssertEqual(generalPlugins.count, 1)
        XCTAssertTrue(generalPlugins.first is SettingGeneralPlugin)
        XCTAssertEqual(generalPlugins.first?.metadata.policy, .alwaysOn)
        XCTAssertTrue(generalPlugins.first?.dependencies.isEmpty == true)
    }

    func testBootedKernelRegistersSharedGeneralFirstWithStableChannelAndOffscreenDetail() async throws {
        let bootstrapper = KernelBootstrapper(
            manifest: LumiCodeAssembly.makeManifest(dataRootDirectory: makeTempDirectory())
        )
        addTeardownBlock { @MainActor in
            await bootstrapper.shutdown()
        }
        await bootstrapper.boot()
        let kernel = try XCTUnwrap(bootstrapper.kernel, "Kernel failed to boot: \(bootstrapper.state)")

        XCTAssertTrue(kernel.isPluginEnabled(id: LumiCodeGeneralSettings.pluginID))
        let plugin = try XCTUnwrap(kernel.resolvePlugin(id: LumiCodeGeneralSettings.pluginID) as? SettingGeneralPlugin)
        XCTAssertEqual(plugin.configuration.applicationName, "LumiCode")

        let manager = try XCTUnwrap(kernel.resolveProvider((any PluginManaging).self))
        XCTAssertFalse(manager.configurablePlugins.contains(where: { $0.id == LumiCodeGeneralSettings.pluginID }))

        let settings = try XCTUnwrap(kernel.resolveProvider((any SettingViewProviding).self))
        let entry = try XCTUnwrap(settings.entries.first(where: { $0.id == LumiCodeGeneralSettings.entryID }))
        XCTAssertEqual(settings.entries.first?.id, "general")
        XCTAssertEqual(settings.selectedEntryID, "general")
        XCTAssertEqual(entry.order, 1)
        XCTAssertEqual(entry.systemImage, "gearshape")
        XCTAssertEqual(settings.entries.filter { $0.id == "general" }.count, 1)

        let updateChannel = try XCTUnwrap(kernel.resolveProvider((any AppUpdateChannelProviding).self))
        XCTAssertEqual(updateChannel.channel, .stable)
        updateChannel.setChannel(.preview)
        XCTAssertEqual(updateChannel.channel, .stable, "LumiCode remains pinned to the Stable release channel")

        let hostingView = NSHostingView(rootView: entry.makeDetailView().frame(width: 720, height: 520))
        hostingView.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        hostingView.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 100_000_000)
        hostingView.layoutSubtreeIfNeeded()

        XCTAssertEqual(hostingView.bounds.size.width, 720)
        XCTAssertEqual(hostingView.bounds.size.height, 520)
        hostingView.removeFromSuperview()
    }

    func testSharedGeneralCheckForUpdatesNotificationTriggersSparkleBridge() async throws {
        let bootstrapper = KernelBootstrapper(
            manifest: LumiCodeAssembly.makeManifest(dataRootDirectory: makeTempDirectory())
        )
        addTeardownBlock { @MainActor in
            await bootstrapper.shutdown()
        }
        await bootstrapper.boot()
        let kernel = try XCTUnwrap(bootstrapper.kernel)
        GeneralSettingsUpdateBridge.shared.install(kernel: kernel)

        let shared = AppUpdateController.shared
        let previousStub = shared.sparkleCheckStub
        defer { shared.sparkleCheckStub = previousStub }

        var checkCount = 0
        shared.sparkleCheckStub = { checkCount += 1 }

        NotificationCenter.default.post(
            name: GeneralSettingsUpdateBridge.checkForUpdatesNotification,
            object: nil
        )
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(checkCount, 1)
        XCTAssertNil(shared.updaterController)
    }
}
