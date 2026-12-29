import AppKit
import KernelCore
import LumiFactory
import LumiThemePack
import LumiUI
import PluginIconCatppuccin
import PluginIconMaterial
import PluginIconSeti
import PluginIconTabler
import ProviderPluginManaging
import ProviderTheme
import SwiftUI
import XCTest
@testable import LumiCode
@testable import PluginProjectFileTree

@MainActor
final class AdditionalIconThemesIntegrationTests: XCTestCase {
    private var tempDirectories: [URL] = []

    override func tearDown() async throws {
        let registry = LumiFileIconThemeRegistry.shared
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
            .appendingPathComponent("LumiCodeAdditionalIconTests-\(UUID().uuidString)", isDirectory: true)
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
            throw NSError(domain: "AdditionalIconThemesIntegrationTests", code: 1)
        }
        return (bootstrapper, kernel)
    }

    func testAdditionalIconPluginsAreDeclaredInProductionAssembly() {
        let manifest = LumiCodeAssembly.makeManifest(dataRootDirectory: makeTempDirectory())
        let plugins = manifest.makePlugins()
        XCTAssertEqual(plugins.count, 19)

        let expected: [(String, (Any) -> Bool)] = [
            (LumiCodeAssembly.iconCatppuccinPluginID, { $0 is IconCatppuccinPlugin }),
            (LumiCodeAssembly.iconSetiPluginID, { $0 is IconSetiPlugin }),
            (LumiCodeAssembly.iconTablerPluginID, { $0 is IconTablerPlugin }),
        ]
        for (id, matches) in expected {
            XCTAssertTrue(LumiCodeAssembly.pluginIDs.contains(id), "Missing plugin ID \(id)")
            let plugin = plugins.first(where: { $0.id == id })
            XCTAssertNotNil(plugin, "Missing plugin instance for \(id)")
            XCTAssertTrue(plugin.map { matches($0) } ?? false, "\(id) has unexpected type \(String(describing: plugin))")
            XCTAssertEqual(plugin?.metadata.policy, .enabledByDefault)
            XCTAssertEqual(plugin?.metadata.policy.isConfigurable, true)
            XCTAssertEqual(plugin?.metadata.policy.enabledByDefault, true)
        }
    }

    func testAllFiveThemesAvailableAndSwitchingChangesFileTreePixels() async throws {
        let registry = LumiFileIconThemeRegistry.shared
        for theme in registry.themes where theme.id != LumiFileIconThemeRegistry.defaultThemeID {
            registry.unregister(themeID: theme.id)
        }
        XCTAssertFalse(registry.hasExplicitSelection)

        let (_, kernel) = try await bootKernel()
        XCTAssertTrue(kernel.isPluginEnabled(id: LumiCodeAssembly.iconMaterialPluginID))
        XCTAssertTrue(kernel.isPluginEnabled(id: LumiCodeAssembly.iconCatppuccinPluginID))
        XCTAssertTrue(kernel.isPluginEnabled(id: LumiCodeAssembly.iconSetiPluginID))
        XCTAssertTrue(kernel.isPluginEnabled(id: LumiCodeAssembly.iconTablerPluginID))

        let expectedThemes: Set<String> = [
            LumiFileIconThemeRegistry.defaultThemeID,
            MaterialFileIconContributor.defaultThemeID,
            CatppuccinFileIconContributor.defaultThemeID,
            SetiFileIconContributor.defaultThemeID,
            TablerFileIconContributor.defaultThemeID,
        ]
        let registeredIDs = Set(registry.themes.map(\.id))
        for id in expectedThemes {
            XCTAssertTrue(registeredIDs.contains(id), "Theme \(id) not registered after boot; got \(registeredIDs)")
        }
        XCTAssertEqual(registry.selectedThemeID, MaterialFileIconContributor.defaultThemeID)

        var bitmaps: [String: NSBitmapImageRep] = [:]
        for id in [
            MaterialFileIconContributor.defaultThemeID,
            CatppuccinFileIconContributor.defaultThemeID,
            SetiFileIconContributor.defaultThemeID,
            TablerFileIconContributor.defaultThemeID,
        ] {
            registry.select(themeID: id)
            XCTAssertEqual(registry.selectedThemeID, id)
            if case .assetImage(let name, let bundle) = registry.icon(for: context(name: "main.swift")) {
                XCTAssertFalse(name.isEmpty)
                XCTAssertNotNil(bundle)
            } else {
                XCTFail("Expected asset icon for main.swift in theme \(id)")
            }
            bitmaps[id] = try renderNodeRow(fileName: "main.swift", registry: registry)
        }

        let themeIDs = [
            MaterialFileIconContributor.defaultThemeID,
            CatppuccinFileIconContributor.defaultThemeID,
            SetiFileIconContributor.defaultThemeID,
            TablerFileIconContributor.defaultThemeID,
        ]
        for i in 0..<themeIDs.count {
            for j in (i + 1)..<themeIDs.count {
                let a = try XCTUnwrap(bitmaps[themeIDs[i]])
                let b = try XCTUnwrap(bitmaps[themeIDs[j]])
                XCTAssertGreaterThan(differingPixels(a, b), 10, "Themes \(themeIDs[i]) and \(themeIDs[j]) produced near-identical NodeRowView pixels")
            }
        }

        let themeProvider = try XCTUnwrap(kernel.resolveProvider((any ThemeProviding).self))
        let appearanceRep = try renderOffscreen(
            ThemeSettingsDetailView(theme: themeProvider, fileIconRegistry: registry)
                .environment(\.horizontalSizeClass, .regular)
                .frame(width: 960, height: 960),
            width: 960,
            height: 960
        )
        var opaqueSamples = 0
        for y in stride(from: 0, to: 960, by: 4) {
            for x in stride(from: 0, to: 960, by: 4) {
                if (appearanceRep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                    opaqueSamples += 1
                }
            }
        }
        XCTAssertGreaterThan(opaqueSamples, 1000)
    }

    func testExplicitSelectionIsNotOverriddenByTogglingOtherIconPlugins() async throws {
        let registry = LumiFileIconThemeRegistry.shared
        for theme in registry.themes where theme.id != LumiFileIconThemeRegistry.defaultThemeID {
            registry.unregister(themeID: theme.id)
        }
        let (_, kernel) = try await bootKernel()
        let manager = try XCTUnwrap(kernel.resolveProvider((any PluginManaging).self))

        registry.select(themeID: CatppuccinFileIconContributor.defaultThemeID)
        XCTAssertEqual(registry.selectedThemeID, CatppuccinFileIconContributor.defaultThemeID)
        XCTAssertTrue(registry.hasExplicitSelection)

        for pluginID in [LumiCodeAssembly.iconSetiPluginID, LumiCodeAssembly.iconTablerPluginID] {
            let disabled = await manager.disablePlugin(id: pluginID)
            XCTAssertTrue(disabled)
            XCTAssertEqual(registry.selectedThemeID, CatppuccinFileIconContributor.defaultThemeID)

            let reenabled = await manager.enablePlugin(id: pluginID)
            XCTAssertTrue(reenabled)
            XCTAssertEqual(registry.selectedThemeID, CatppuccinFileIconContributor.defaultThemeID)
            XCTAssertTrue(registry.hasExplicitSelection)
        }
    }

    func testDisablingSelectedAdditionalThemeFallsBackAndReenableDoesNotSteal() async throws {
        let registry = LumiFileIconThemeRegistry.shared
        for theme in registry.themes where theme.id != LumiFileIconThemeRegistry.defaultThemeID {
            registry.unregister(themeID: theme.id)
        }
        let (_, kernel) = try await bootKernel()
        let manager = try XCTUnwrap(kernel.resolveProvider((any PluginManaging).self))

        let pairs: [(String, String)] = [
            (LumiCodeAssembly.iconCatppuccinPluginID, CatppuccinFileIconContributor.defaultThemeID),
            (LumiCodeAssembly.iconSetiPluginID, SetiFileIconContributor.defaultThemeID),
            (LumiCodeAssembly.iconTablerPluginID, TablerFileIconContributor.defaultThemeID),
        ]
        for (pluginID, themeID) in pairs {
            registry.select(themeID: themeID)
            XCTAssertEqual(registry.selectedThemeID, themeID)

            let disabled = await manager.disablePlugin(id: pluginID)
            XCTAssertTrue(disabled)
            XCTAssertFalse(registry.themes.contains(where: { $0.id == themeID }))
            XCTAssertEqual(registry.selectedThemeID, LumiFileIconThemeRegistry.defaultThemeID)
            XCTAssertFalse(registry.hasExplicitSelection)

            let reenabled = await manager.enablePlugin(id: pluginID)
            XCTAssertTrue(reenabled)
            XCTAssertTrue(registry.themes.contains(where: { $0.id == themeID }))
            XCTAssertEqual(registry.selectedThemeID, LumiFileIconThemeRegistry.defaultThemeID, "Re-enabling \(pluginID) must not override user's default selection")
        }
    }

    private func makePalette() -> FileTreeRowPalette {
        FileTreeRowPalette(
            theme: LumiFallbackChromeTheme(),
            uiTheme: LumiDefaultTheme(),
            appearance: NSAppearance(named: .aqua)!
        )
    }

    private func renderNodeRow(fileName: String, registry: LumiFileIconThemeRegistry) throws -> NSBitmapImageRep {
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
            appearanceID: "additional-icon-test-\(UUID().uuidString)",
            fileIconRegistry: registry
        )
        .frame(width: 240, height: 28)
        return try renderOffscreen(row, width: 240, height: 28)
    }

    private func differingPixels(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
        var count = 0
        for y in 0..<28 {
            for x in 4..<40 {
                guard let ca = a.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      let cb = b.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                    continue
                }
                if abs(ca.redComponent - cb.redComponent) > 0.08
                    || abs(ca.greenComponent - cb.greenComponent) > 0.08
                    || abs(ca.blueComponent - cb.blueComponent) > 0.08
                    || abs(ca.alphaComponent - cb.alphaComponent) > 0.15 {
                    count += 1
                }
            }
        }
        return count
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
            throw NSError(domain: "AdditionalIconThemesIntegrationTests", code: 2)
        }
        rep.size = NSSize(width: CGFloat(width), height: CGFloat(height))
        hostingView.cacheDisplay(in: NSRect(x: 0, y: 0, width: width, height: height), to: rep)
        return rep
    }
}
