import AppKit
import KernelCore
import LumiFactory
import LumiThemePack
import LumiUI
import PluginIconMaterial
import ProviderPluginManaging
import ProviderTheme
import SwiftUI
import XCTest
@testable import LumiCode
@testable import PluginProjectFileTree

@MainActor
final class FileIconMaterialIntegrationTests: XCTestCase {
    private var tempDirectories: [URL] = []

    override func tearDown() async throws {
        let registry = LumiFileIconThemeRegistry.shared
        if registry.selectedThemeID == MaterialFileIconContributor.defaultThemeID {
            registry.unregister(themeID: MaterialFileIconContributor.defaultThemeID)
        }
        for theme in registry.themes where theme.id != LumiFileIconThemeRegistry.defaultThemeID {
            registry.unregister(themeID: theme.id)
        }
        for url in tempDirectories {
            try? FileManager.default.removeItem(at: url)
        }
        tempDirectories.removeAll()
        try await super.tearDown()
    }

    private func makeTempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LumiCodeIconTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        tempDirectories.append(resolved)
        return resolved
    }

    private func context(name: String, isDirectory: Bool = false, isExpanded: Bool = false) -> LumiFileIconContext {
        LumiFileIconContext(
            url: URL(fileURLWithPath: "/tmp/\(name)", isDirectory: isDirectory),
            fileName: name,
            fileExtension: (name as NSString).pathExtension,
            isDirectory: isDirectory,
            isExpanded: isExpanded,
            projectRootPath: "/tmp"
        )
    }

    private func assetName(_ icon: LumiFileIcon) -> String? {
        guard case .assetImage(let name, _) = icon else { return nil }
        return name
    }

    private func bootKernel(dataRoot: URL? = nil) async throws -> (KernelBootstrapper, KernelCoreContainer) {
        let bootstrapper = KernelBootstrapper(
            manifest: LumiCodeAssembly.makeManifest(dataRootDirectory: dataRoot ?? makeTempDirectory())
        )
        addTeardownBlock { @MainActor in
            await bootstrapper.shutdown()
        }
        await bootstrapper.boot()
        guard let kernel = bootstrapper.kernel else {
            XCTFail("Kernel failed to boot: \(bootstrapper.state)")
            throw NSError(domain: "FileIconMaterialIntegrationTests", code: 1)
        }
        return (bootstrapper, kernel)
    }

    func testIconMaterialIsDeclaredInProductionAssemblyWithEnabledByDefaultPolicy() {
        let manifest = LumiCodeAssembly.makeManifest(dataRootDirectory: makeTempDirectory())
        let plugins = manifest.makePlugins()
        XCTAssertEqual(plugins.count, 20)
        XCTAssertTrue(LumiCodeAssembly.pluginIDs.contains(LumiCodeAssembly.iconMaterialPluginID))

        let plugin = plugins.first(where: { $0.id == LumiCodeAssembly.iconMaterialPluginID })
        XCTAssertNotNil(plugin as? IconMaterialPlugin)
        XCTAssertEqual(plugin?.metadata.policy, .enabledByDefault)
        XCTAssertTrue(plugin?.metadata.policy.isConfigurable ?? false)
    }

    func testPluginLifecycleSwitchesFileTreeIconsAndRestoresDefaultOnDisable() async throws {
        let registry = LumiFileIconThemeRegistry.shared
        registry.unregister(themeID: MaterialFileIconContributor.defaultThemeID)
        XCTAssertFalse(registry.hasExplicitSelection)

        let (_, kernel) = try await bootKernel()
        XCTAssertTrue(kernel.isPluginEnabled(id: LumiCodeAssembly.iconMaterialPluginID))

        let manager = try XCTUnwrap(kernel.resolveProvider((any PluginManaging).self))
        XCTAssertTrue(manager.isEnabled(id: LumiCodeAssembly.iconMaterialPluginID))
        XCTAssertTrue(manager.configurablePlugins.contains(where: { $0.id == LumiCodeAssembly.iconMaterialPluginID }))

        XCTAssertEqual(registry.selectedThemeID, MaterialFileIconContributor.defaultThemeID)
        XCTAssertEqual(assetName(registry.icon(for: context(name: "main.swift"))), "swift")
        XCTAssertEqual(assetName(registry.icon(for: context(name: "config.json"))), "json")
        let closedFolder = assetName(registry.icon(for: context(name: "Sources", isDirectory: true, isExpanded: false)))
        let openFolder = assetName(registry.icon(for: context(name: "Sources", isDirectory: true, isExpanded: true)))
        XCTAssertNotNil(closedFolder)
        XCTAssertNotNil(openFolder)
        XCTAssertNotEqual(closedFolder, openFolder)

        try renderNodeRowAndAssertColoredPixels(fileName: "main.swift", registry: registry)

        let appearanceRendered = try renderAppearanceViewOffscreen(
            themeProvider: try XCTUnwrap(kernel.resolveProvider((any ThemeProviding).self)),
            registry: registry
        )
        XCTAssertTrue(appearanceRendered)

        let disabled = await manager.disablePlugin(id: LumiCodeAssembly.iconMaterialPluginID)
        XCTAssertTrue(disabled)
        XCTAssertEqual(registry.selectedThemeID, LumiFileIconThemeRegistry.defaultThemeID)
        XCTAssertFalse(registry.themes.contains(where: { $0.id == MaterialFileIconContributor.defaultThemeID }))
        if case .assetImage(let name, _) = registry.icon(for: context(name: "main.swift")) {
            XCTAssertNotEqual(name, "swift")
        }

        let reenabled = await manager.enablePlugin(id: LumiCodeAssembly.iconMaterialPluginID)
        XCTAssertTrue(reenabled)
        XCTAssertEqual(registry.selectedThemeID, MaterialFileIconContributor.defaultThemeID)
        XCTAssertEqual(assetName(registry.icon(for: context(name: "main.swift"))), "swift")
    }

    func testDisabledMaterialChoicePersistsAcrossKernelReboot() async throws {
        let dataRoot = makeTempDirectory()
        let (bootstrapper1, kernel1) = try await bootKernel(dataRoot: dataRoot)
        XCTAssertTrue(LumiFileIconThemeRegistry.shared.selectedThemeID == MaterialFileIconContributor.defaultThemeID)

        let manager1 = try XCTUnwrap(kernel1.resolveProvider((any PluginManaging).self))
        let disabled = await manager1.disablePlugin(id: LumiCodeAssembly.iconMaterialPluginID)
        XCTAssertTrue(disabled)
        await bootstrapper1.shutdown()

        let (_, kernel2) = try await bootKernel(dataRoot: dataRoot)
        XCTAssertFalse(kernel2.isPluginEnabled(id: LumiCodeAssembly.iconMaterialPluginID))
        XCTAssertEqual(LumiFileIconThemeRegistry.shared.selectedThemeID, LumiFileIconThemeRegistry.defaultThemeID)
        XCTAssertFalse(LumiFileIconThemeRegistry.shared.themes.contains(where: { $0.id == MaterialFileIconContributor.defaultThemeID }))

        let manager2 = try XCTUnwrap(kernel2.resolveProvider((any PluginManaging).self))
        let reenabled = await manager2.enablePlugin(id: LumiCodeAssembly.iconMaterialPluginID)
        XCTAssertTrue(reenabled)
        XCTAssertEqual(LumiFileIconThemeRegistry.shared.selectedThemeID, MaterialFileIconContributor.defaultThemeID)
    }

    private func makePalette() -> FileTreeRowPalette {
        FileTreeRowPalette(
            theme: LumiFallbackChromeTheme(),
            uiTheme: LumiDefaultTheme(),
            appearance: NSAppearance(named: .aqua)!
        )
    }

    private func renderNodeRowAndAssertColoredPixels(fileName: String, registry: LumiFileIconThemeRegistry) throws {
        let row = NodeRowView(
            item: FileTreeNodeItem(
                url: URL(fileURLWithPath: "/tmp/\(fileName)"),
                depth: 0,
                isDirectory: false,
                isExpanded: false,
                projectRootPath: "/tmp"
            ),
            isSelected: false,
            isHovered: false,
            gitStatus: nil,
            palette: makePalette(),
            colorScheme: .light,
            appearanceID: "test-\(UUID().uuidString)",
            fileIconRegistry: registry
        )
        .frame(width: 240, height: 28)

        let rep = try renderOffscreen(row, width: 240, height: 28)
        var coloredPixels = 0
        for y in 0..<28 {
            for x in 0..<40 {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.3 else {
                    continue
                }
                var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
                color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
                if saturation > 0.25 {
                    coloredPixels += 1
                }
            }
        }
        XCTAssertGreaterThan(coloredPixels, 10, "Expected colorful Material icon pixels in NodeRowView icon area")
    }

    private func renderAppearanceViewOffscreen(themeProvider: any ThemeProviding, registry: LumiFileIconThemeRegistry) throws -> Bool {
        let view = ThemeSettingsDetailView(theme: themeProvider, fileIconRegistry: registry)
            .environment(\.horizontalSizeClass, .regular)
            .frame(width: 960, height: 720)
        let rep = try renderOffscreen(view, width: 960, height: 720)
        var opaquePixels = 0
        for y in stride(from: 0, to: 720, by: 4) {
            for x in stride(from: 0, to: 960, by: 4) {
                if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                    opaquePixels += 1
                }
            }
        }
        return opaquePixels > 1000
    }

    private func renderOffscreen<V: View>(_ view: V, width: Int, height: Int) throws -> NSBitmapImageRep {
        let hostingView = NSHostingView(rootView: view)
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        hostingView.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        hostingView.layoutSubtreeIfNeeded()
        defer { hostingView.removeFromSuperview() }

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "FileIconMaterialIntegrationTests", code: 2)
        }
        rep.size = NSSize(width: CGFloat(width), height: CGFloat(height))
        hostingView.cacheDisplay(in: NSRect(x: 0, y: 0, width: width, height: height), to: rep)
        return rep
    }
}
