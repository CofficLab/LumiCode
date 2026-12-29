import Foundation

enum EditorSurfaceContentKind: Equatable {
    case sourceEditor
    case loading
    case binaryPreview(URL)
    case loadError(String)
    case empty
}

enum EditorSurfaceContentResolver {
    static func resolve(
        currentFileURL: URL?,
        hasContent: Bool,
        hasTextSurfaceCoordinators: Bool,
        isBinaryFile: Bool,
        isFileLoadInProgress: Bool,
        fileLoadErrorMessage: String?
    ) -> EditorSurfaceContentKind {
        if !isBinaryFile, hasContent, hasTextSurfaceCoordinators {
            return .sourceEditor
        }
        // 二进制文件没有文本 content（恒为 nil），加载下一文件期间不能把旧二进制当已完成结果展示。
        if isFileLoadInProgress {
            return .loading
        }
        if isBinaryFile, let currentFileURL {
            return .binaryPreview(currentFileURL)
        }
        if let fileLoadErrorMessage, !fileLoadErrorMessage.isEmpty {
            return .loadError(fileLoadErrorMessage)
        }
        return .empty
    }
}
