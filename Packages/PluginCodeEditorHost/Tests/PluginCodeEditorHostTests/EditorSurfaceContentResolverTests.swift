import AppKit
import Foundation
import SwiftUI
import Testing
@testable import EditorService
@testable import PluginCodeEditorHost

@MainActor
struct EditorSurfaceContentResolverTests {
    private let webpURL = URL(fileURLWithPath: "/tmp/sample.webp")
    private let pngURL = URL(fileURLWithPath: "/tmp/sample.png")
    private let textURL = URL(fileURLWithPath: "/tmp/sample.swift")

    @Test("binary file with nil text content resolves to binary preview, not empty state")
    func binaryFileResolvesToPreview() {
        let kind = EditorSurfaceContentResolver.resolve(
            currentFileURL: webpURL,
            hasContent: false,
            hasTextSurfaceCoordinators: false,
            isBinaryFile: true,
            isFileLoadInProgress: false,
            fileLoadErrorMessage: nil
        )
        #expect(kind == .binaryPreview(webpURL))
        #expect(kind != .empty)
    }

    @Test("custom file surface overrides binary preview when plugin surface is registered and falls back when withdrawn")
    func customSurfaceOverridesAndFallsBack() {
        let sqliteURL = URL(fileURLWithPath: "/tmp/app.sqlite")
        let registered = EditorSurfaceContentResolver.resolve(
            currentFileURL: sqliteURL,
            hasContent: false,
            hasTextSurfaceCoordinators: false,
            isBinaryFile: true,
            isFileLoadInProgress: false,
            fileLoadErrorMessage: nil,
            hasCustomSurface: true
        )
        #expect(registered == .customSurface(sqliteURL))

        let withdrawn = EditorSurfaceContentResolver.resolve(
            currentFileURL: sqliteURL,
            hasContent: false,
            hasTextSurfaceCoordinators: false,
            isBinaryFile: true,
            isFileLoadInProgress: false,
            fileLoadErrorMessage: nil,
            hasCustomSurface: false
        )
        #expect(withdrawn == .binaryPreview(sqliteURL))
    }

    @Test("switching from one binary file to another shows loading instead of stale preview")
    func binarySwitchInProgressShowsLoading() {
        let kind = EditorSurfaceContentResolver.resolve(
            currentFileURL: webpURL,
            hasContent: false,
            hasTextSurfaceCoordinators: false,
            isBinaryFile: true,
            isFileLoadInProgress: true,
            fileLoadErrorMessage: nil
        )
        #expect(kind == .loading)
    }

    @Test("switching from binary to text while text is loading shows loading")
    func binaryToTextSwitchInProgressShowsLoading() {
        let kind = EditorSurfaceContentResolver.resolve(
            currentFileURL: webpURL,
            hasContent: false,
            hasTextSurfaceCoordinators: false,
            isBinaryFile: true,
            isFileLoadInProgress: true,
            fileLoadErrorMessage: nil
        )
        #expect(kind == .loading)
    }

    @Test("loaded text buffer renders source editor, including during reload")
    func textBufferRendersSourceEditor() {
        for isLoading in [false, true] {
            let kind = EditorSurfaceContentResolver.resolve(
                currentFileURL: textURL,
                hasContent: true,
                hasTextSurfaceCoordinators: true,
                isBinaryFile: false,
                isFileLoadInProgress: isLoading,
                fileLoadErrorMessage: nil
            )
            #expect(kind == .sourceEditor)
        }
    }

    @Test("initial text load without content and coordinators shows loading")
    func initialTextLoadShowsLoading() {
        let kind = EditorSurfaceContentResolver.resolve(
            currentFileURL: textURL,
            hasContent: false,
            hasTextSurfaceCoordinators: false,
            isBinaryFile: false,
            isFileLoadInProgress: true,
            fileLoadErrorMessage: nil
        )
        #expect(kind == .loading)
    }

    @Test("file load failure shows error message instead of no-file-open placeholder")
    func loadErrorResolvesToErrorView() {
        let kind = EditorSurfaceContentResolver.resolve(
            currentFileURL: nil,
            hasContent: false,
            hasTextSurfaceCoordinators: false,
            isBinaryFile: false,
            isFileLoadInProgress: false,
            fileLoadErrorMessage: "The file couldn’t be opened because it isn’t in the correct format."
        )
        #expect(kind == .loadError("The file couldn’t be opened because it isn’t in the correct format."))
    }

    @Test("empty state appears only when nothing is open, loading, binary, or failed")
    func emptyStateResolves() {
        let kind = EditorSurfaceContentResolver.resolve(
            currentFileURL: nil,
            hasContent: false,
            hasTextSurfaceCoordinators: false,
            isBinaryFile: false,
            isFileLoadInProgress: false,
            fileLoadErrorMessage: nil
        )
        #expect(kind == .empty)
    }

    @Test("image file detection covers webp and common raster/vector formats only")
    func imageFileDetection() {
        for ext in ["webp", "WEBP", "png", "jpg", "jpeg", "gif", "heic", "bmp", "tiff", "svg"] {
            #expect(BinaryFilePreviewSupport.isImageFile(URL(fileURLWithPath: "/tmp/a.\(ext)")))
        }
        for ext in ["pdf", "zip", "dmg", "bin", "mov", "swift"] {
            #expect(!BinaryFilePreviewSupport.isImageFile(URL(fileURLWithPath: "/tmp/a.\(ext)")))
        }
        #expect(!BinaryFilePreviewSupport.isImageFile(URL(fileURLWithPath: "/tmp/noextension")))
    }

    @Test("real webp decodes via NSImage with expected pixel size")
    func webpImageDecoding() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BinaryPreviewTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let webpURL = directory.appendingPathComponent("tiny.webp")
        try Self.tinyWebPData.write(to: webpURL)

        let image = await BinaryFilePreviewSupport.loadImage(from: webpURL)
        #expect(image != nil)
        if let image {
            #expect(BinaryFilePreviewSupport.pixelSize(of: image) == CGSize(width: 2, height: 3))
        }
        #expect(!BinaryFilePreviewSupport.fileSizeText(for: webpURL).isEmpty)
    }

    @Test("EditorState binary load produces preview state end-to-end for webp and generic binary")
    func editorStateBinaryLoadEndToEnd() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BinaryLoadStateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let webpURL = directory.appendingPathComponent("photo.webp")
        let binURL = directory.appendingPathComponent("data.bin")
        let textURL = directory.appendingPathComponent("note.txt")
        try Self.tinyWebPData.write(to: webpURL)
        try Data([0x00, 0xFF, 0xFE, 0x01, 0x00, 0x7F]).write(to: binURL)
        try "hello editor\n".write(to: textURL, atomically: true, encoding: .utf8)

        let service = EditorService(editorExtensionRegistry: EditorExtensionRegistry())
        defer { service.cleanupForTeardown() }

        for binaryURL in [webpURL, binURL] {
            service.state.loadFile(from: binaryURL)
            try await waitUntil {
                !service.state.isFileLoadInProgress && service.state.currentFileURL == binaryURL
            }
            #expect(service.state.isBinaryFile)
            #expect(service.state.content == nil)
            #expect(service.state.fileLoadErrorMessage == nil)

            let kind = EditorSurfaceContentResolver.resolve(
                currentFileURL: service.state.currentFileURL,
                hasContent: service.state.content != nil,
                hasTextSurfaceCoordinators: false,
                isBinaryFile: service.state.isBinaryFile,
                isFileLoadInProgress: service.state.isFileLoadInProgress,
                fileLoadErrorMessage: service.state.fileLoadErrorMessage
            )
            #expect(kind == .binaryPreview(binaryURL))

            let hostingView = NSHostingView(rootView: EditorSurfaceView(state: service.state))
            hostingView.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
            hostingView.layoutSubtreeIfNeeded()
            #expect(hostingView.bounds.width == 640)
        }

        service.state.loadFile(from: textURL)
        try await waitUntil {
            !service.state.isFileLoadInProgress
                && service.state.currentFileURL == textURL
                && service.state.content?.string == "hello editor\n"
        }
        #expect(!service.state.isBinaryFile)
        #expect(service.state.fileLoadErrorMessage == nil)
    }

    static let tinyWebPData = Data(
        base64Encoded: "UklGRjIAAABXRUJQVlA4ICYAAAAwAQCdASoCAAMAAgA0JaAAA3AA/uuN3//6tD//lof/8tD9uwAAAA=="
    )!

    private func waitUntil(
        timeout: TimeInterval = 3,
        condition: @escaping @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        Issue.record("Timed out waiting for editor state condition")
    }
}
