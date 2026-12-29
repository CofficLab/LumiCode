# TerminalPlugin

Native terminal plugin built on SwiftTerm and `KitTerminalCore`, contributing a tabbed terminal view to the host's bottom panel (`PanelBottomProviding`).

## Features

- **Bottom-panel terminal tab**: Registers a single `PanelBottomItem` without taking over the host's rail, activity bar, or editor content.
- **Multiple terminal tabs**: Supports creating, selecting, and closing shell sessions in the current project directory.
- **Session persistence across view rebuilds**: Sessions live in shared view models; collapsing and re-expanding the panel does not restart running shells.
- **Theme bridge**: Uses the active Lumi editor theme for terminal colors.
- **Lifecycle cleanup**: Disabling or shutting down the plugin withdraws its bottom-panel entry and closes its owned terminal sessions.

## Usage

```swift
import TerminalPlugin

// Default: enabled by default (user-configurable), bottom panel only.
let plugin = TerminalPlugin()

// Custom policy, or opt-in full-screen ActivityBar workspace:
let activityBarPlugin = TerminalPlugin(policy: .disabledByDefault, showsActivityBarEntry: true)
```

`policy` defaults to `.enabledByDefault` so fresh installs have the terminal enabled while allowing users to toggle it from a Plugin Management settings page. User overrides are persisted by the kernel's `PluginEnabledStateStore`.

## Dependencies

- [LumiKernel](https://github.com/lumi-softworks/LumiKernel) (`KernelCore`)
- [LumiProviders](https://github.com/lumi-softworks/LumiProviders)
- [LumiUI](https://github.com/lumi-softworks/LumiUI)
- [LumiLocalization](https://github.com/lumi-softworks/LumiLocalization)
- [LumiLogging](https://github.com/lumi-softworks/LumiLogging)
- [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (`1.20.0 ..< 1.99.0`)
- Local packages: `../KitTerminalCore`, `../ProviderPanelBottom`

## Testing

```sh
swift test
```

## License

Licensed under the **GNU General Public License v3.0**, matching the LumiCode host repository. Third-party dependencies remain under their respective licenses.
