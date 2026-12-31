import AppKit
import KernelCore
import LumiFactory
import LumiThemePack
import LumiUI
import PluginIconCatppuccin
import PluginIconMaterial
import PluginIconSeti
import PluginIconTabler
import ProviderPanelBottom
import ProviderPluginManaging
import ProviderProject
import ProviderTheme
import SwiftUI
import XCTest
@testable import LumiCode
@testable import PluginProjectFileTree
@testable import PluginProjectFiles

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
        XCTAssertEqual(plugins.count, 21)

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

@MainActor
final class WorkbenchSurfaceHierarchyTests: XCTestCase {
    private static let deepRGB = (r: CGFloat(16.0 / 255.0), g: CGFloat(42.0 / 255.0), b: CGFloat(68.0 / 255.0))
    private static let surfaceRGB = (r: CGFloat(232.0 / 255.0), g: CGFloat(216.0 / 255.0), b: CGFloat(32.0 / 255.0))

    private var savedTheme: (any LumiUITheme)?

    override func setUp() async throws {
        try await super.setUp()
        savedTheme = await MainActor.run { LumiUIThemeStore.shared.theme }
    }

    override func tearDown() async throws {
        if let savedTheme {
            await MainActor.run { setTheme(savedTheme) }
        }
        savedTheme = nil
        try await super.tearDown()
    }

    private struct HierarchyTheme: LumiUITheme {
        let id = "workbench-hierarchy-test"
        let name = "Workbench Hierarchy Test"
        let primary = Color(red: 0.0, green: 0.478, blue: 0.8)
        let primarySecondary = Color(red: 0.0, green: 0.478, blue: 0.8)
        let textPrimary = Color.white
        let textSecondary = Color.gray
        let textTertiary = Color.gray
        let textDisabled = Color.gray
        let background: Color
        let surface: Color
        let elevatedSurface = Color.gray
        let overlay = Color.gray
        let divider = Color.gray
        let success = Color.green
        let warning = Color.yellow
        let error = Color.red
        let info = Color.blue
    }

    @MainActor
    private final class StubProjectCapability: ProjectFilesProjectCapability {
        var currentProject: ProjectInfo?
        var openFileURLs: [URL]
        var currentFileURL: URL?

        init(openFileURLs: [URL], currentFileURL: URL?) {
            self.openFileURLs = openFileURLs
            self.currentFileURL = currentFileURL
        }

        func activateFile(_ fileURL: URL) {
            currentFileURL = fileURL
        }

        func closeFile(_ fileURL: URL) {
            openFileURLs.removeAll { $0 == fileURL }
            if currentFileURL == fileURL {
                currentFileURL = openFileURLs.first
            }
        }

        func updateCurrentFile(_ fileURL: URL?) {
            currentFileURL = fileURL
        }
    }

    func testFileTreeScrollViewIsTransparentAndRevealsChromeLayer() throws {
        let controller = FileTreeCollectionViewController()
        addTeardownBlock { @MainActor in
            controller.view.removeFromSuperview()
        }

        let backdropColor = NSColor(srgbRed: Self.deepRGB.r, green: Self.deepRGB.g, blue: Self.deepRGB.b, alpha: 1)
        let backdrop = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 400))
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = backdropColor.cgColor

        controller.view.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addSubview(controller.view)
        NSLayoutConstraint.activate([
            controller.view.topAnchor.constraint(equalTo: backdrop.topAnchor),
            controller.view.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            controller.view.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
        ])
        backdrop.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        backdrop.layoutSubtreeIfNeeded()

        let scrollViews = allSubviews(of: controller.view).compactMap { $0 as? NSScrollView }
        let scrollView = try XCTUnwrap(scrollViews.first, "File tree must embed an NSScrollView")
        XCTAssertFalse(scrollView.drawsBackground, "NSScrollView.drawsBackground must be false so sidebar theme color shows through")
        XCTAssertLessThan(scrollView.backgroundColor.alphaComponent, 0.01)

        let collections = allSubviews(of: controller.view).compactMap { $0 as? NSCollectionView }
        if let cv = collections.first {
            XCTAssertTrue(cv.backgroundColors.allSatisfy { $0.alphaComponent < 0.01 })
        }

        let rep = try renderAppKitOffscreen(backdrop, width: 320, height: 400)
        let chromePixels = countPixels(in: rep) { isClose($0, backdropColor, tolerance: 0.04) }
        XCTAssertGreaterThan(chromePixels, 100_000, "File tree must let chrome background (#102A44) show through; matched \(chromePixels) px")
    }

    func testTabStripContainerUsesChromeLayerAndActiveTabUsesEditorLayer() throws {
        let deep = NSColor(srgbRed: Self.deepRGB.r, green: Self.deepRGB.g, blue: Self.deepRGB.b, alpha: 1)
        let surface = NSColor(srgbRed: Self.surfaceRGB.r, green: Self.surfaceRGB.g, blue: Self.surfaceRGB.b, alpha: 1)
        setTheme(HierarchyTheme(
            background: Color(red: Self.deepRGB.r, green: Self.deepRGB.g, blue: Self.deepRGB.b),
            surface: Color(red: Self.surfaceRGB.r, green: Self.surfaceRGB.g, blue: Self.surfaceRGB.b)
        ))

        let fileA = URL(fileURLWithPath: "/tmp/HierarchyA.swift")
        let fileB = URL(fileURLWithPath: "/tmp/HierarchyB.swift")
        let stub = StubProjectCapability(openFileURLs: [fileA, fileB], currentFileURL: fileA)
        let viewModel = ProjectFilesTabViewModel(projectCapability: stub)
        XCTAssertEqual(viewModel.tabState.fileURLs, [fileA, fileB])
        XCTAssertEqual(viewModel.tabState.activeFileURL, fileA)

        let view = ProjectFilesTabStripView(viewModel: viewModel)
            .frame(width: 360, height: 40)
        let rep = try renderSwiftUIOffscreen(view, width: 360, height: 40)

        for (x, y) in [(357, 20), (2, 20), (357, 12), (357, 28)] {
            let pixel = try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            XCTAssertTrue(
                isClose(pixel, deep, tolerance: 0.06),
                "Tab strip container pixel (\(x),\(y)) should be chrome theme.background, got \(pixel)"
            )
        }

        let goldColumnSamples = (8...32).compactMap { y -> NSColor? in
            rep.colorAt(x: 12, y: y)?.usingColorSpace(.sRGB)
        }
        let surfaceMatches = goldColumnSamples.filter { isClose($0, surface, tolerance: 0.15) }.count
        XCTAssertGreaterThanOrEqual(surfaceMatches, 8, "Active tab fill should use editor layer theme.surface, matched \(surfaceMatches)/25 samples")
    }

    func testBottomPanelPaintsEditorSurfaceLayerOverWindowChrome() throws {
        let deep = NSColor(srgbRed: Self.deepRGB.r, green: Self.deepRGB.g, blue: Self.deepRGB.b, alpha: 1)
        let surface = NSColor(srgbRed: Self.surfaceRGB.r, green: Self.surfaceRGB.g, blue: Self.surfaceRGB.b, alpha: 1)
        setTheme(HierarchyTheme(
            background: Color(red: Self.deepRGB.r, green: Self.deepRGB.g, blue: Self.deepRGB.b),
            surface: Color(red: Self.surfaceRGB.r, green: Self.surfaceRGB.g, blue: Self.surfaceRGB.b)
        ))

        let provider = PanelBottomProvider()
        let view = ZStack {
            Color(red: Self.deepRGB.r, green: Self.deepRGB.g, blue: Self.deepRGB.b)
            PanelBottomView(provider: provider)
        }
        .frame(width: 360, height: 200)

        let rep = try renderSwiftUIOffscreen(view, width: 360, height: 200)
        let surfacePixels = countPixels(in: rep) { isClose($0, surface, tolerance: 0.08) }
        let deepPixels = countPixels(in: rep) { isClose($0, deep, tolerance: 0.06) }
        XCTAssertGreaterThan(surfacePixels, 25_000, "Bottom panel should paint editor surface layer, got \(surfacePixels) px")
        XCTAssertLessThan(deepPixels, 2_000, "Bottom panel must not leak window chrome deep color, got \(deepPixels) px")
    }

    func testVsCodeOfficialLayerHexesAndAdapterMapping() throws {
        let dark = LumiThemeCatalog.vscodeDark.palette
        XCTAssertEqual(dark.backgroundDeep.dark.uppercased(), "252526")
        XCTAssertEqual(dark.backgroundMedium.dark.uppercased(), "1E1E1E")
        XCTAssertEqual(dark.backgroundLight.dark.uppercased(), "2D2D2D")

        let auto = LumiThemeCatalog.vscodeAuto.palette
        XCTAssertEqual(auto.backgroundDeep.dark.uppercased(), "252526")
        XCTAssertEqual(auto.backgroundMedium.dark.uppercased(), "1E1E1E")
        XCTAssertEqual(auto.backgroundDeep.light.uppercased(), "F3F3F3")
        XCTAssertEqual(auto.backgroundMedium.light.uppercased(), "FFFFFF")

        XCTAssertEqual(LumiThemeCatalog.all.count, 31)
        for theme in LumiThemeCatalog.all {
            XCTAssertNotEqual(theme.palette.backgroundDeep.light.uppercased(), theme.palette.backgroundMedium.light.uppercased(), theme.id)
            XCTAssertNotEqual(theme.palette.backgroundDeep.dark.uppercased(), theme.palette.backgroundMedium.dark.uppercased(), theme.id)
        }

        let chrome = LumiPaletteChromeTheme(theme: LumiThemeCatalog.vscodeDark, colorScheme: .dark)
        XCTAssertEqual(chrome.sidebarBackgroundColor(), chrome.atmosphereColors().deep)
        let adapter = ChromeToUIThemeAdapter(chrome: chrome)
        let chromeBg = try XCTUnwrap(NSColor(adapter.background).usingColorSpace(.sRGB))
        let editorBg = try XCTUnwrap(NSColor(adapter.surface).usingColorSpace(.sRGB))
        XCTAssertEqual(Double(chromeBg.redComponent), Double(0x25) / 255.0, accuracy: 0.01)
        XCTAssertEqual(Double(chromeBg.greenComponent), Double(0x25) / 255.0, accuracy: 0.01)
        XCTAssertEqual(Double(chromeBg.blueComponent), Double(0x26) / 255.0, accuracy: 0.01)
        XCTAssertEqual(Double(editorBg.redComponent), Double(0x1E) / 255.0, accuracy: 0.01)
        XCTAssertEqual(Double(editorBg.greenComponent), Double(0x1E) / 255.0, accuracy: 0.01)
        XCTAssertEqual(Double(editorBg.blueComponent), Double(0x1E) / 255.0, accuracy: 0.01)
    }

    private func allSubviews(of root: NSView) -> [NSView] {
        root.subviews.flatMap { [$0] + allSubviews(of: $0) }
    }

    private func isClose(_ a: NSColor, _ b: NSColor, tolerance: CGFloat) -> Bool {
        abs(a.redComponent - b.redComponent) <= tolerance
            && abs(a.greenComponent - b.greenComponent) <= tolerance
            && abs(a.blueComponent - b.blueComponent) <= tolerance
    }

    private func countPixels(in rep: NSBitmapImageRep, where predicate: (NSColor) -> Bool) -> Int {
        var count = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), predicate(c) {
                    count += 1
                }
            }
        }
        return count
    }

    private func renderAppKitOffscreen(_ view: NSView, width: Int, height: Int) throws -> NSBitmapImageRep {
        try renderIntoRep(view, width: width, height: height)
    }

    private func renderSwiftUIOffscreen<V: View>(_ view: V, width: Int, height: Int) throws -> NSBitmapImageRep {
        let hostingView = NSHostingView(rootView: view)
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        defer { hostingView.removeFromSuperview() }
        return try renderIntoRep(hostingView, width: width, height: height)
    }

    private func renderIntoRep(_ view: NSView, width: Int, height: Int) throws -> NSBitmapImageRep {
        view.frame = NSRect(x: 0, y: 0, width: width, height: height)
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        view.layoutSubtreeIfNeeded()

        let rep = try XCTUnwrap(NSBitmapImageRep(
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
        ))
        rep.size = NSSize(width: CGFloat(width), height: CGFloat(height))
        view.cacheDisplay(in: NSRect(x: 0, y: 0, width: width, height: height), to: rep)
        return rep
    }
}
