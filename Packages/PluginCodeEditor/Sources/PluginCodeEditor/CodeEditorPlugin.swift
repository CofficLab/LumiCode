import KernelCore
import LumiLoggingKit
import os
import ProviderContentView
import ProviderEditor
import ProviderProject
import ProviderRailView
import ProviderRootView
import ProviderTheme
import SwiftUI

@MainActor
public final class CodeEditorPlugin: SuperPlugin, SuperLog {
    nonisolated static let logger = Logger(subsystem: "com.coffic.lumi.plugin.code-editor", category: "CodeEditor")
    public static let pluginID = "com.coffic.lumi.plugin.code-editor"

    public let id = pluginID
    public let order = 82
    public let dependencies = [
        "com.coffic.lumi.plugin.editor-host",
        "com.coffic.lumi.plugin.project-file-tree",
    ]
    public let metadata = PluginMetadata(
        id: pluginID,
        name: CodeEditorLocalization.string("Code Editor"),
        description: CodeEditorLocalization.string("Browse projects and edit source files in a VS Code-style workspace."),
        version: "1.0.0",
        category: .editor,
        stage: .preview,
        policy: .alwaysOn
    )

    private var viewModel: CodeEditorViewModel?
    private var editor: (any EditorProviding)?
    private var projectObserver: CodeEditorProjectObserver?
    private var themeObserver: CodeEditorThemeObserver?
    private weak var contentView: (any ContentViewProviding)?
    private weak var railView: (any RailViewProviding)?
    private weak var rootView: (any RootViewProviding)?

    public init() {}

    public func onBoot(kernel: KernelCoreContainer) throws {
        try installContributions(kernel: kernel)
    }

    public func onEnable(kernel: KernelCoreContainer) async throws {
        try installContributions(kernel: kernel)
    }

    public func onDisable(kernel: KernelCoreContainer) async throws {
        try uninstallContributions()
    }

    public func onShutdown(kernel: KernelCoreContainer) throws {
        try uninstallContributions()
    }

    private func installContributions(kernel: KernelCoreContainer) throws {
        guard let editor = kernel.resolveProvider(EditorProviding.self) else {
            throw KernelCoreError.providerNotRegistered(type: EditorProviding.self)
        }
        guard let surface = kernel.resolveProvider(EditorSurfaceProviding.self) else {
            throw KernelCoreError.providerNotRegistered(type: EditorSurfaceProviding.self)
        }
        guard let project = kernel.resolveProvider((any ProjectProviding).self) else {
            throw KernelCoreError.providerNotRegistered(type: (any ProjectProviding).self)
        }
        guard let contentView = kernel.resolveProvider((any ContentViewProviding).self) else {
            throw KernelCoreError.providerNotRegistered(type: (any ContentViewProviding).self)
        }

        try uninstallContributions()

        let viewModel = CodeEditorViewModel(editor: editor)
        viewModel.updateCurrentFile(project.currentFileURL)
        let projectObserver = CodeEditorProjectObserver(project: project) { [weak viewModel] fileURL in
            viewModel?.updateCurrentFile(fileURL)
        }
        let themeObserver = kernel
            .resolveProvider((any ThemeProviding).self)
            .map { CodeEditorThemeObserver(theme: $0, editor: editor) }
        themeObserver?.start()

        self.viewModel = viewModel
        self.editor = editor
        self.projectObserver = projectObserver
        self.themeObserver = themeObserver
        self.contentView = contentView
        self.railView = kernel.resolveProvider((any RailViewProviding).self)
        self.rootView = kernel.resolveProvider((any RootViewProviding).self)

        railView?.setVisibleCategories([.fileTree])
        railView?.activateTab(id: "explorer")
        rootView?.setRailViewVisible(railView?.hasVisibleTabs ?? false)
        rootView?.setContentFooterViewHidden(true)
        rootView?.setTrailingPane(nil)
        contentView.setContentView(AnyView(EditorWorkbenchView(
            viewModel: viewModel,
            surface: surface
        )))
    }

    private func uninstallContributions() throws {
        contentView?.setContentView(nil)
        projectObserver?.cancel()
        projectObserver = nil
        themeObserver?.cancel()
        themeObserver = nil
        viewModel = nil
        editor = nil
        contentView = nil
        railView = nil
        rootView = nil
    }
}
