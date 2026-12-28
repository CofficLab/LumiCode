# LumiCode

A minimal, native macOS code editor built on Lumi's `LumiFactory` plugin architecture.

LumiCode keeps only the essentials: a file tree on the left, the current file on the right with an open-file tab bar, and Tree-sitter syntax highlighting. There is no chat panel, AI agent, activity bar, toolbar, bottom panel, or status bar item.

## Features

- **Left file tree**: Browse the opened folder's directory tree (`explorer` rail tab).
- **Code editor with tabs**: Open and switch between source files in the main content area.
- **Tree-sitter syntax highlighting**: Built-in grammars and highlight queries for Swift, JavaScript, TypeScript, TSX, JSON, Markdown, Python, Shell, and YAML.
- **Flexible opening**: Open a folder via **Open Folder…** (`⌘O`), or open folders and source files from Finder / Dock (external files automatically switch to their containing folder when needed).
- **Isolated storage**: Uses its own application data directory, separate from Lumi and other sibling apps.

## Architecture

The host manifest in `LumiApp/LumiApp.swift` assembles the app with `LumiFactory` and exactly six plugins:

| Plugin | Responsibility |
| --- | --- |
| `CodeEditorHostPlugin` | Registers `EditorProviding` and `EditorSurfaceProviding` |
| `CodeEditorLanguagesPlugin` | Registers built-in languages and Tree-sitter grammars |
| `ProjectsPlugin` | Project state, recent projects, and persistence |
| `ProjectFileTreePlugin` | File tree rail tab (`explorer`) |
| `ProjectFilesPlugin` | Open-file management and document lifecycle |
| `CodeEditorPlugin` | Workbench view, project-to-editor synchronization, and theme bridging |

`RootViewProviding` and `RailViewProviding` come from LumiFactory's workbench layout with the toolbar, welcome placeholder, footer, and trailing pane disabled.

## Download

Prebuilt, signed, and notarized releases are published on [GitHub Releases](https://github.com/CofficLab/LumiCode/releases). Download the `arm64` disk image for Apple Silicon Macs or `x86_64` for Intel Macs, then drag `LumiCode.app` to **Applications**.

## Automated Releases

`.github/workflows/release.yml` runs on every push to `main` (and can also be triggered manually via **Actions → Release → Run workflow**, with an optional semantic version override):

1. **`prepare`** computes an immutable `release-metadata.json` (semantic version from Conventional Commits or the Xcode config, build number, and `v<version>` tag).
2. **`build`** produces separate single-architecture Release archives for `arm64` and `x86_64` without publishing credentials.
3. **`publish`** verifies and restores both archives, signs them with Developer ID (hardened runtime), builds branded DMGs, notarizes and staples them with Apple, and publishes a GitHub Release with both DMGs and their dSYM bundles. Failed runs can be re-run safely because the draft release is only published once all assets pass verification.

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
