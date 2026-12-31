import AppKit
import Foundation
import KernelCore
import LumiFactory
import PluginEditorPreview
import ProviderPanelBottom
import ProviderPluginManaging
import ProviderProject
import ProviderRootView
import SwiftUI
import XCTest
@testable import LumiCode

@MainActor
final class EditorPreviewIntegrationTests: XCTestCase {
    private var tempDirectories: [URL] = []

    override func tearDown() async throws {
        for url in tempDirectories {
            try? FileManager.default.removeItem(at: url)
        }
        tempDirectories.removeAll()
        try await super.tearDown()
    }

    private func makeTempDirectory(_ prefix: String = "LumiCodePreviewTests") -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        tempDirectories.append(resolved)
        return resolved
    }

    private func bootKernel() async throws -> KernelCoreContainer {
        let root = makeTempDirectory()
        let bootstrapper = KernelBootstrapper(
            manifest: LumiCodeAssembly.makeManifest(dataRootDirectory: root)
        )
        addTeardownBlock { @MainActor in
            await bootstrapper.shutdown()
        }
        await bootstrapper.boot()
        guard let kernel = bootstrapper.kernel else {
            XCTFail("Kernel failed to boot: \(bootstrapper.state)")
            throw NSError(domain: "EditorPreviewIntegrationTests", code: 1)
        }
        return kernel
    }

    private func previewItems(in panelBottom: any PanelBottomProviding) -> [PanelBottomItem] {
        panelBottom.items.filter { $0.ownerPluginID == LumiCodeAssembly.editorPreviewPluginID }
    }

    private func renderPreviewBitmap(_ view: AnyView) -> NSBitmapImageRep? {
        let width = 640
        let height = 360
        let hostingView = NSHostingView(rootView: view.frame(width: CGFloat(width), height: CGFloat(height)))
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: height)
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
        ) else { return nil }
        rep.size = NSSize(width: width, height: height)
        hostingView.cacheDisplay(in: NSRect(x: 0, y: 0, width: width, height: height), to: rep)
        return rep
    }

    private static func differingBodyPixels(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
        var count = 0
        for y in 50..<330 {
            for x in 20..<620 {
                guard let ca = a.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      let cb = b.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if abs(ca.redComponent - cb.redComponent) > 0.15
                    || abs(ca.greenComponent - cb.greenComponent) > 0.15
                    || abs(ca.blueComponent - cb.blueComponent) > 0.15 {
                    count += 1
                }
            }
        }
        return count
    }

    private static func bluePixels(in rep: NSBitmapImageRep) -> Int {
        var count = 0
        for y in 50..<330 {
            for x in 20..<620 {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.alphaComponent > 0.5, color.blueComponent > 0.8, color.redComponent < 0.1 {
                    count += 1
                }
            }
        }
        return count
    }

    private func waitUntil(
        timeoutNanoseconds: UInt64 = 3_000_000_000,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        if condition() { return true }
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
        while DispatchTime.now().uptimeNanoseconds < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if condition() { return true }
        }
        return condition()
    }

    func testEditorPreviewDeclaredInProductionAssemblyWithEnabledByDefaultPolicy() {
        let manifest = LumiCodeAssembly.makeManifest(dataRootDirectory: makeTempDirectory())
        let plugins = manifest.makePlugins()

        XCTAssertEqual(plugins.map(\.id), LumiCodeAssembly.pluginIDs)
        XCTAssertTrue(LumiCodeAssembly.pluginIDs.contains(LumiCodeAssembly.editorPreviewPluginID))

        let plugin = plugins.first(where: { $0.id == LumiCodeAssembly.editorPreviewPluginID })
        XCTAssertNotNil(plugin as? EditorPreviewPlugin)
        XCTAssertEqual(plugin?.metadata.policy, .enabledByDefault)
        XCTAssertTrue(plugin?.metadata.policy.isConfigurable ?? false)
        XCTAssertTrue(plugin?.dependencies.contains("com.coffic.lumi.plugin.projects") ?? false)
    }

    func testMarkdownAndImageSelectionRegistersPreviewTabAndRendersOffscreen() async throws {
        let kernel = try await bootKernel()
        let project = try XCTUnwrap(kernel.resolveProvider((any ProjectProviding).self))
        let panelBottom = try XCTUnwrap(kernel.resolveProvider((any PanelBottomProviding).self))
        let root = try XCTUnwrap(kernel.resolveProvider((any RootViewProviding).self))

        let folder = makeTempDirectory("MarkdownPreviewProject")
        let mdFile = folder.appendingPathComponent("README.md")
        let emptyMdFile = folder.appendingPathComponent("Empty.md")
        let txtFile = folder.appendingPathComponent("notes.txt")
        let swiftFile = folder.appendingPathComponent("main.swift")
        try "# LumiCode Preview\n\nHello **Markdown** preview.\n\nRendered body content with bold and *italic* text.\n".write(to: mdFile, atomically: true, encoding: .utf8)
        try "".write(to: emptyMdFile, atomically: true, encoding: .utf8)
        try "plain text".write(to: txtFile, atomically: true, encoding: .utf8)
        try "let x = 1\n".write(to: swiftFile, atomically: true, encoding: .utf8)

        let pngURL = folder.appendingPathComponent("icon.png")
        let image = NSImage(size: NSSize(width: 32, height: 32))
        image.lockFocus()
        NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 32, height: 32).fill()
        image.unlockFocus()
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        let pngData = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try pngData.write(to: pngURL)

        XCTAssertTrue(previewItems(in: panelBottom).isEmpty, "No Preview tab before a file is selected")

        try await project.openProject(at: folder.path, reason: .userSelected)
        project.pinFile(emptyMdFile)
        XCTAssertEqual(previewItems(in: panelBottom).count, 1, "Selecting an empty Markdown file must register the Preview tab")
        let emptyPreviewItem = try XCTUnwrap(previewItems(in: panelBottom).first)
        panelBottom.selectItem(id: emptyPreviewItem.id)
        try? await Task.sleep(nanoseconds: 300_000_000)
        let emptyRep = try XCTUnwrap(renderPreviewBitmap(emptyPreviewItem.makeView()))

        project.pinFile(mdFile)
        XCTAssertEqual(project.currentFileURL?.standardizedFileURL, mdFile.standardizedFileURL)
        XCTAssertEqual(previewItems(in: panelBottom).count, 1, "Selecting a Markdown file must keep the Preview tab")
        let previewItem = try XCTUnwrap(previewItems(in: panelBottom).first)
        XCTAssertEqual(previewItem.systemImage, "eye")
        panelBottom.selectItem(id: previewItem.id)
        XCTAssertEqual(panelBottom.activeItemID, previewItem.id)
        XCTAssertFalse(root.isContentFooterViewHidden)
        XCTAssertNotNil(root.contentFooterView)

        let renderedMarkdown = await waitUntil {
            guard let rep = self.renderPreviewBitmap(previewItem.makeView()) else { return false }
            return Self.differingBodyPixels(rep, emptyRep) > 200
        }
        XCTAssertTrue(renderedMarkdown, "Markdown body content must render pixels distinct from an empty Markdown document")

        project.pinFile(pngURL)
        XCTAssertEqual(previewItems(in: panelBottom).count, 1, "Selecting an image must keep the Preview tab available")
        let imagePreviewItem = try XCTUnwrap(previewItems(in: panelBottom).first)
        panelBottom.selectItem(id: imagePreviewItem.id)
        let renderedImage = await waitUntil {
            guard let rep = self.renderPreviewBitmap(imagePreviewItem.makeView()) else { return false }
            return Self.bluePixels(in: rep) > 500
        }
        XCTAssertTrue(renderedImage, "Selected PNG image must decode and render blue pixels in the Preview view")

        project.pinFile(txtFile)
        XCTAssertTrue(previewItems(in: panelBottom).isEmpty, "Switching to an unsupported text file must withdraw the Preview tab")

        project.pinFile(swiftFile)
        XCTAssertTrue(previewItems(in: panelBottom).isEmpty)

        project.pinFile(mdFile)
        XCTAssertEqual(previewItems(in: panelBottom).count, 1)

        project.closeFile(mdFile)
        project.updateCurrentFile(nil)
        XCTAssertTrue(previewItems(in: panelBottom).isEmpty, "Clearing the current file must withdraw the Preview tab")
    }

    func testPreviewTabDrivesBottomPanelFooterIndependentlyOfTerminal() async throws {
        let kernel = try await bootKernel()
        let project = try XCTUnwrap(kernel.resolveProvider((any ProjectProviding).self))
        let panelBottom = try XCTUnwrap(kernel.resolveProvider((any PanelBottomProviding).self))
        let root = try XCTUnwrap(kernel.resolveProvider((any RootViewProviding).self))
        let manager = try XCTUnwrap(kernel.resolveProvider((any PluginManaging).self))

        let folder = makeTempDirectory("PreviewOnlyFooterProject")
        let mdFile = folder.appendingPathComponent("guide.md")
        let swiftFile = folder.appendingPathComponent("main.swift")
        try "# Guide\n".write(to: mdFile, atomically: true, encoding: .utf8)
        try "let y = 2\n".write(to: swiftFile, atomically: true, encoding: .utf8)

        let disabledTerminal = await manager.disablePlugin(id: LumiCodeAssembly.terminalPluginID)
        XCTAssertTrue(disabledTerminal)
        XCTAssertFalse(panelBottom.hasVisibleItems)
        XCTAssertNil(root.contentFooterView)

        try await project.openProject(at: folder.path, reason: .userSelected)
        project.pinFile(mdFile)
        XCTAssertEqual(panelBottom.items.count, 1)
        XCTAssertEqual(previewItems(in: panelBottom).count, 1)
        XCTAssertNotNil(root.contentFooterView)
        XCTAssertFalse(root.isContentFooterViewHidden)

        project.pinFile(swiftFile)
        XCTAssertFalse(panelBottom.hasVisibleItems)
        XCTAssertNil(root.contentFooterView)
        XCTAssertTrue(root.isContentFooterViewHidden)

        project.pinFile(mdFile)
        XCTAssertTrue(panelBottom.hasVisibleItems)
        XCTAssertNotNil(root.contentFooterView)
        XCTAssertFalse(root.isContentFooterViewHidden)
    }

    func testDisableAndReEnableEditorPreviewViaPluginManaging() async throws {
        let kernel = try await bootKernel()
        let project = try XCTUnwrap(kernel.resolveProvider((any ProjectProviding).self))
        let panelBottom = try XCTUnwrap(kernel.resolveProvider((any PanelBottomProviding).self))
        let manager = try XCTUnwrap(kernel.resolveProvider((any PluginManaging).self))

        let folder = makeTempDirectory("PreviewToggleProject")
        let mdA = folder.appendingPathComponent("a.md")
        let mdB = folder.appendingPathComponent("b.md")
        try "# A\n".write(to: mdA, atomically: true, encoding: .utf8)
        try "# B\n".write(to: mdB, atomically: true, encoding: .utf8)

        try await project.openProject(at: folder.path, reason: .userSelected)
        project.pinFile(mdA)
        XCTAssertEqual(previewItems(in: panelBottom).count, 1)
        XCTAssertTrue(manager.configurablePlugins.contains(where: { $0.id == LumiCodeAssembly.editorPreviewPluginID }))

        let disabled = await manager.disablePlugin(id: LumiCodeAssembly.editorPreviewPluginID)
        XCTAssertTrue(disabled, "disablePlugin failed: \(String(describing: manager.lastErrorDescription))")
        XCTAssertTrue(previewItems(in: panelBottom).isEmpty)

        project.pinFile(mdB)
        XCTAssertTrue(previewItems(in: panelBottom).isEmpty, "Disabled Preview plugin must not re-register when switching files")

        let enabled = await manager.enablePlugin(id: LumiCodeAssembly.editorPreviewPluginID)
        XCTAssertTrue(enabled, "enablePlugin failed: \(String(describing: manager.lastErrorDescription))")
        XCTAssertEqual(previewItems(in: panelBottom).count, 1, "Re-enabling Preview must sync the current Markdown file")

        let reRendered = await manager.disablePlugin(id: LumiCodeAssembly.editorPreviewPluginID)
        XCTAssertTrue(reRendered)
        XCTAssertTrue(previewItems(in: panelBottom).isEmpty)
    }
}
