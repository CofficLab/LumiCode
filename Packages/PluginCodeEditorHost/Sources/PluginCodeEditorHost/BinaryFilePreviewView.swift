import AppKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

enum BinaryFilePreviewSupport {
    private static let fallbackImageExtensions: Set<String> = [
        "webp", "png", "jpg", "jpeg", "gif", "heic", "heif", "bmp", "tiff", "tif", "ico", "icns", "svg",
    ]

    static func isImageFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if fallbackImageExtensions.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .image)
    }

    static func pixelSize(of image: NSImage) -> CGSize {
        if let rep = image.representations.first(where: { $0.pixelsWide > 0 && $0.pixelsHigh > 0 }) {
            return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return image.size
    }

    static func fileSizeText(for url: URL) -> String {
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    static func loadImage(from url: URL) async -> NSImage? {
        await Task.detached(priority: .userInitiated) {
            NSImage(contentsOf: url)
        }.value
    }
}

struct BinaryFilePreviewView: View {
    let url: URL

    @State private var image: NSImage?
    @State private var didFailImageLoad = false

    var body: some View {
        Group {
            if let image {
                imageContent(image)
            } else if didFailImageLoad || !BinaryFilePreviewSupport.isImageFile(url) {
                QuickLookPreviewView(url: url)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            image = nil
            didFailImageLoad = false
            guard BinaryFilePreviewSupport.isImageFile(url) else { return }
            let targetURL = url
            let loaded = await BinaryFilePreviewSupport.loadImage(from: targetURL)
            guard !Task.isCancelled else { return }
            image = loaded
            didFailImageLoad = loaded == nil
        }
    }

    private func imageContent(_ image: NSImage) -> some View {
        let pixelSize = BinaryFilePreviewSupport.pixelSize(of: image)
        return VStack(spacing: 0) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 8) {
                Text("\(Int(pixelSize.width)) × \(Int(pixelSize.height))")
                Text("·")
                Text(BinaryFilePreviewSupport.fileSizeText(for: url))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }
}

struct QuickLookPreviewView: NSViewRepresentable {
    let url: URL

    func makeCoordinator() -> () { () }

    func makeNSView(context: Context) -> QLPreviewView {
        let view: QLPreviewView = QLPreviewView(frame: .zero, style: .normal)
        view.autostarts = false
        // 标签切换只会移除视图而不关闭窗口，由 dismantleNSView 显式释放预览。
        view.shouldCloseWithWindow = false
        view.previewItem = url as QLPreviewItem
        return view
    }

    func updateNSView(_ nsView: QLPreviewView, context: Context) {
        if (nsView.previewItem as? URL)?.standardizedFileURL != url.standardizedFileURL {
            nsView.previewItem = url as QLPreviewItem
            nsView.refreshPreviewItem()
        }
    }

    static func dismantleNSView(_ nsView: QLPreviewView, coordinator: ()) {
        nsView.close()
    }
}
