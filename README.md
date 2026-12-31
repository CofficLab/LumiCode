# LumiCode

A minimal, native macOS code editor built on Lumi's `LumiFactory` plugin architecture.

LumiCode keeps only the essentials: a file tree on the left, the current file on the right with an open-file tab bar, Tree-sitter syntax highlighting, a built-in read-only SQLite database viewer (enabled by default), and an integrated bottom panel with a terminal and Markdown/image preview (both enabled by default), plus a native Settings window with General, Appearance, Plugin Manager, Projects, About, and Lumi's theme system. There is no chat panel, AI agent, activity bar, or status bar item.

## Features

- **Left file tree**: Browse the opened folder's directory tree (`explorer` rail tab).
- **Code editor with tabs**: Open and switch between source files in the main content area.
- **Bottom terminal panel**: Integrated shell sessions in a bottom panel tab above the editor, **enabled by default**. Click the terminal icon at the top-right of the toolbar (next to Settings) or the chevron in the panel header to collapse/expand it; collapse keeps running shells alive, and clicking the toolbar terminal icon while the Terminal plugin is disabled re-enables it. Terminal sessions start in the current project directory when a folder is open.
- **Markdown & image preview**: A **Preview** tab in the bottom panel, **enabled by default**, renders the selected Markdown (`.md`, `.markdown`, `.mdown`, `.mkdn`, `.mkd`) or image file using `KitMarkdown`. Markdown reloads silently when the file changes on disk (e.g. after saving in the editor or an external edit). The tab appears only while a previewable file is selected, and the bottom panel footer is shown whenever Terminal or Preview has items (even with Terminal disabled). Toggle it independently in **Settings → Plugin Manager**.
- **Built-in SQLite database viewer**: Clicking a `.sqlite`, `.sqlite3`, or `.db` file in the file tree (or opening it in the editor area) replaces the editor surface with a full read-only database GUI (`KitDatabaseViewer` via `PluginDatabasePreview`), **enabled by default**: tables/views sidebar with search and system-table toggle, sortable/filterable/paginated data grid with cell inspector and CSV/TSV/JSON export, schema inspector (columns, indexes, foreign keys, DDL), and a SQL query tab. Queries run against a `SQLITE_OPEN_READONLY` connection with `PRAGMA query_only = ON`, statement read-only checks, and row limits, so browsing or running SQL never modifies the database file. Toggle it independently in **Settings → Plugin Manager** to fall back to the default binary preview.
- **Plugin Manager**: Open **Settings → Plugin Manager** (`puzzlepiece.extension` icon) to enable or disable user-configurable plugins (including Terminal, Editor Preview, and Database Preview). A fresh install starts with Terminal, Editor Preview, and Database Preview enabled; your choice is persisted per app data directory and restored on next launch.
- **Tree-sitter syntax highlighting**: Built-in grammars and highlight queries for Swift, JavaScript, TypeScript, TSX, JSON, Markdown, Python, Shell, and YAML.
- **Settings window**: Click the gear button at the top-right of the toolbar or press `⌘,` to open Settings, with General, Appearance, Plugin Manager, Projects, and About pages. Both the **General** page (`LumiPluginSettingGeneral`) and the **About** page (`LumiPluginAbout`, listing the project site, legal links, and other Coffic Lab products) come from shared packages.
- **Lumi theme system**: Choose from 34 built-in and catalog color themes in **Settings → Appearance**; app chrome and editor syntax colors switch together and the selection is persisted. Appearance also includes **File Icon Theme** selection with previews: the Material Icon Theme plugin (`IconMaterialPlugin`, powered by Material Icon Theme SVGs) is enabled by default and auto-selected when no icon theme has been chosen. Three additional icon plugins — `IconCatppuccinPlugin` (Catppuccin pastel icons), `IconSetiPlugin` (classic VS Code Seti icons), and `IconTablerPlugin` (monochrome Tabler line icons) — are also enabled by default without overriding the current selection. All four can be toggled in **Plugin Manager**, with automatic fallback to Lumi's built-in SF Symbol icons when the active icon plugin is disabled.
- **Automatic updates (Stable)**: Built-in [Sparkle](https://sparkle-project.org) updater checks per-architecture Stable appcasts on GitHub Releases, verifies EdDSA signatures and Developer ID code signatures, and installs updates in place. Automatic background checks are enabled by default; trigger a manual check via **LumiCode → Check for Updates…** or **Settings → General → Check for Updates**.
- **Flexible opening**: Open a folder via **Open Folder…** (`⌘O`), or open folders and source files from Finder / Dock (external files automatically switch to their containing folder when needed).
- **Isolated storage**: Uses its own application data directory, separate from Lumi and other sibling apps.

## Architecture

The host manifest in `LumiApp/LumiApp.swift` assembles the app with `LumiFactory` and twenty-one plugins:

| Plugin | Responsibility |
| --- | --- |
| `PanelBottomPlugin` | Hosts `PanelBottomProviding`, installs the bottom-panel tab container into the content footer, and adds the toolbar terminal toggle button |
| `CodeEditorHostPlugin` | Registers `EditorProviding` and `EditorSurfaceProviding` |
| `CodeEditorLanguagesPlugin` | Registers built-in languages and Tree-sitter grammars |
| `ProjectsPlugin` | Project state, recent projects, and persistence |
| `ProjectFileTreePlugin` | File tree rail tab (`explorer`) |
| `ProjectFilesPlugin` | Open-file management and document lifecycle |
| `CodeEditorPlugin` | Workbench view, project-to-editor synchronization, and theme bridging |
| `EditorPreviewPlugin` | Markdown and image preview in a bottom-panel **Preview** tab (`Packages/PluginEditorPreview`, rendered with local `Packages/LumiKitMarkdown`) with `.enabledByDefault` policy |
| `DatabasePreviewPlugin` | Read-only SQLite GUI (`.sqlite`, `.sqlite3`, `.db`) in the main editor surface via `EditorFileSurfaceRegistry`, backed by local `Packages/PluginDatabasePreview` and `Packages/KitDatabaseViewer` with `.enabledByDefault` policy |
| `PluginSettingView` | Settings window shell and sidebar (`SettingViewProviding`) |
| `SettingViewHostPlugin` | Keeps the settings provider registered as a host provider |
| `SettingGeneralPlugin` | General settings page from `LumiPluginSettingGeneral` (`1.4.1`): app bundle/version info and Stable Check for Updates (bridged to Sparkle via `GeneralSettingsUpdateBridge`), with unsupported CLI/manuals/diagnostics/uninstall sections and duplicate menu/website links disabled |
| `ThemePackPlugin` | Lumi theme catalog, Appearance settings page, and theme registration |
| `SettingsToolbarPlugin` | Settings gear button at the trailing end of the toolbar (opens the settings window via `lumi.openSettings`) |
| `PluginPluginManager` | Plugin Manager settings page from `LumiPluginPluginManager` (`1.8.1`), listing and toggling `policy.isConfigurable` plugins |
| `TerminalPlugin` | Terminal plugin (`Packages/PluginTerminal`, module `TerminalPlugin`) with `.enabledByDefault` policy and bottom-panel-only integration (`showsActivityBarEntry: false`), backed by `KitTerminalCore` and `ProviderPanelBottom` |
| `AboutPlugin` | About settings page from `LumiPluginAbout` (`3.1.3`), injecting LumiCode's project site and Coffic Lab legal links alongside the shared product catalog |
| `IconMaterialPlugin` | Material file icon theme from `LumiPluginIconMaterial` (`1.0.0`), registering colorful vector file/folder icons with `.enabledByDefault` policy (user-toggleable in Plugin Manager) |
| `IconCatppuccinPlugin` | Catppuccin pastel file icon theme from `LumiPluginIconCatppuccin` (`1.0.0`), `.enabledByDefault` and opt-in selection (does not override an existing icon theme) |
| `IconSetiPlugin` | Classic VS Code Seti file icon theme from `LumiPluginIconSeti` (`1.0.0`), `.enabledByDefault` and opt-in selection (uses built-in folders plus Seti file icons) |
| `IconTablerPlugin` | Minimal monochrome Tabler line icon theme from `LumiPluginIconTabler` (`1.0.0`), `.enabledByDefault` and opt-in selection |

`RootViewProviding` and `RailViewProviding` come from LumiFactory's workbench layout with the toolbar enabled and the welcome placeholder and trailing pane disabled. The content footer hosts `PanelBottomView`, which lazy-mounts and keeps panel tab views alive; the footer is shown while Terminal (or another bottom-panel contributor) has items and is expanded, and is uninstalled when all contributors are disabled. `LumiFactory` provides the Settings window scene, `⌘,` shortcut, theme synchronization, editor theme observer, plugin enable-state persistence (`PluginEnabledStateStore` exposed through `PluginManaging`), and the app menu **Check for Updates…** command (wired to `manifest.features.checkForUpdates`).

Preview rendering uses two local packages alongside Lumi's shared `ProviderPanelBottom` contract: `Packages/PluginEditorPreview` (synced from Lumi's editor preview plugin) and `Packages/LumiKitMarkdown` (vendored from `LumiKitMarkdown` `1.0.2`, commit `78b57d4`). `LumiKitMarkdown` is vendored rather than consumed remotely because upstream `ChimeHQ/SwiftTreeSitter` removed its `0.25.x` tags; the local `Packages/LumiKitMarkdown/Package.swift` points `SwiftTreeSitter` at `Packages/SwiftTreeSitter` (the same commit `08ef81e`) and pins `tree-sitter-swift` / `tree-sitter-typescript` to the same revisions as `PluginCodeEditorLanguages`.

Database preview is shared across the Lumi family through three layers, with canonical sources in the Lumi repository's `Packages/` and synchronized copies in this repository's `Packages/`:

1. `ProviderEditor` (`EditorFileSurfaceRegistry` / `EditorFileSurfaceProviding` contract): `PluginCodeEditorHost`'s `EditorSurfaceView` checks `EditorFileSurfaceRegistry.shared` before binary/text surfaces and renders a registered provider's view for matching file extensions.
2. `Packages/KitDatabaseViewer`: standalone read-only SQLite engine (`SQLiteDatabaseEngine` actor), generation-guarded `DatabaseViewerViewModel`, native SwiftUI database GUI, and CSV/TSV/JSON export.
3. `Packages/PluginDatabasePreview`: thin `SuperPlugin` wrapper that only writes `EditorFileSurfaceRegistry` in `onBoot`/`onEnable` and withdraws in `onDisable`/`onShutdown` (never in `onRegister`, never touching `ExternalFileOpening` or `ContentViewProviding`, so full database clients like Lode / Lumi's `DatabaseManagerPlugin` keep their own external-open flows untouched).

Software updates are owned by the host (`AppUpdateController` in `LumiApp/AppUpdateController.swift`), which wraps Sparkle's `SPUStandardUpdaterController` with a per-architecture feed URL (`appcast-arm64.xml` on Apple Silicon, `appcast-x86_64.xml` on Intel) from `https://github.com/CofficLab/LumiCode/releases/latest/download/`. Sparkle is pinned to `2.10.1` in `LumiCode.xcodeproj/project.xcproj`, and `SUPublicEDKey` in `LumiApp/LumiCode-Info.plist` matches the repository's EdDSA private key.

> **Note:** Automatic updates are available starting with `v1.2.0`. Copies of `v1.0.0` or `v1.1.0` do not contain Sparkle and must be replaced manually by downloading a `v1.2.0` (or newer) DMG once; updates after that are automatic.

## Download

Prebuilt, signed, and notarized releases are published on [GitHub Releases](https://github.com/CofficLab/LumiCode/releases). Download the `arm64` disk image for Apple Silicon Macs or `x86_64` for Intel Macs, then drag `LumiCode.app` to **Applications**.

## Automated Releases

`.github/workflows/release.yml` runs on every push to `main` (and can also be triggered manually via **Actions → Release → Run workflow**, with an optional semantic version override):

1. **`prepare`** computes an immutable `release-metadata.json` (semantic version from Conventional Commits or the Xcode config, build number, and `v<version>` tag).
2. **`build`** produces separate single-architecture Release archives for `arm64` and `x86_64` without publishing credentials.
3. **`publish`** verifies and restores both archives, signs them with Developer ID (hardened runtime), builds branded DMGs, notarizes and staples them with Apple, generates and EdDSA-signs per-architecture Sparkle appcasts (`appcast-arm64.xml` and `appcast-x86_64.xml`), and publishes a GitHub Release with both DMGs, both appcasts, and their dSYM bundles. Failed runs can be re-run safely because the draft release is only published once all assets pass verification.

Appcast signing uses Sparkle's `generate_appcast` (pinned to `2.10.1` with SHA-256 verification via `.github/scripts/install-sparkle-tools.sh`) and the repository Actions secret `SPARKLE_PRIVATE_KEY` (base64 Ed25519 private seed matching `SUPublicEDKey`). Each post-processed appcast is verified with `sign_update --verify` against its final DMG and included in the immutable `final-assets-manifest.json` recovery bundle before publication.

## Requirements

- macOS 14.0 or later
- Xcode 27 or later (the project uses Xcode's `project.xcproj` format)
- Network access on first build so Swift Package Manager can fetch public dependencies from GitHub

## Build & Run

In Xcode, open `LumiCode.xcodeproj`, select the `LumiCode` scheme, and run (`⌘R`).

Or from the command line:

```sh
xcodebuild \
  -project LumiCode.xcodeproj \
  -scheme LumiCode \
  -configuration Debug \
  -destination 'platform=macOS' \
  build
```

The built app is placed in Xcode's default DerivedData directory (`~/Library/Developer/Xcode/DerivedData/LumiCode-*/Build/Products/Debug/LumiCode.app`).

## Test

Run the unit test suite with `xcodebuild`:

```sh
xcodebuild test \
  -project LumiCode.xcodeproj \
  -scheme LumiCode \
  -configuration Debug \
  -destination 'platform=macOS'
```

The tests use an isolated host manifest and temporary data directories, so the test host does not open application windows and cleans up after itself.

## License

LumiCode is open-source software licensed under the **GNU General Public License v3.0**. See [LICENSE](LICENSE) for the full license text. Third-party Swift packages and bundled tree-sitter grammars remain under their respective licenses.
