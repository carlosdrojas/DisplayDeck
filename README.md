# DisplayDeck

A free macOS menu bar app for controlling your monitors. Change brightness, turn a display off without unplugging it, and more.

## Features

- **Brightness** for built-in and external displays, plus contrast and volume on monitors that support them
- **Disconnect and reconnect** external displays with a switch
- **Blackout** a screen while keeping it connected
- **Resolution, refresh rate, rotation, mirroring** and main display
- **HiDPI** for sharper text on lower-resolution monitors
- **Virtual displays** for screen sharing or running without a monitor

## Install

You need an Apple Silicon Mac on macOS 13 or later, and Apple's command line tools (`xcode-select --install`).

```sh
curl -fsSL https://raw.githubusercontent.com/carlosdrojas/DisplayDeck/main/install.sh | zsh
```

Or from a clone:

```sh
git clone https://github.com/carlosdrojas/DisplayDeck.git
cd DisplayDeck
./install.sh
```

This builds the app on your Mac, puts it in `/Applications` and opens it. Run it again to update.

## Shortcuts

| Keys | Action |
| :-- | :-- |
| ⌃⌥⌘R | Reconnect every display and reset colors |
| ⌃⌥⌘↑ / ⌃⌥⌘↓ | Brightness of the display under the pointer |
| ⌃⌥⌘6 | Tile Safari windows in a 3×2 grid on the display under the pointer |

The Safari shortcut moves extra tabs into their own windows to fill the grid. macOS asks for permission the first time you use it.

## Troubleshooting

- **A display didn't come back:** press ⌃⌥⌘R. If that doesn't work, unplug and replug it, or restart the Mac.
- **Brightness says "Software":** the monitor isn't answering DDC commands, so DisplayDeck dims the picture instead. Turn on DDC/CI in the monitor's menu. Some hubs and adapters block it.

DisplayDeck uses private macOS APIs, so it can't be on the App Store and a macOS update could break some features.

## Uninstall

Turn off **Launch at login**, quit DisplayDeck, then delete it from `/Applications`.

## License

[MIT](LICENSE)
