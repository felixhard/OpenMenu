# OpenMenu

An open-source, native macOS menu bar utility: window switcher, clipboard
history, system monitoring, window snapping, and small quality-of-life tools -
in one lightweight app. Free and MIT-licensed, inspired by the feature set of
apps like [OneMenu](https://coffeebreak.software/one-menu/).

## Install OpenMenu

For Apple silicon and Intel Macs running macOS 15 (Sequoia) or later.

1. [Download OpenMenu.dmg](https://github.com/felixhard/OpenMenu/releases/latest/download/OpenMenu.dmg).
2. Open the disk image, drag **OpenMenu** onto **Applications**, then eject the disk image.
3. Launch **OpenMenu** from Applications. This release is ad-hoc signed and has not been notarized by Apple. If macOS blocks the first launch, follow [Apple’s instructions for opening an app from an unidentified developer](https://support.apple.com/guide/mac-help/mh40616/mac).
4. In the welcome window, choose **Get Started → Grant**. Enable **OpenMenu** under **System Settings → Privacy & Security → Accessibility**, then finish setup. Hold **⌘ Tab** and click a window to switch to it.

## Features

- **Menu bar panel** - live CPU / memory / disk dials and feature toggles in a
  glass drop-down
- **Window Switcher** - ⌘ Tab (or ⌥ Tab) across *all* windows, including
  minimized and off-Space ones
- **Clipboard History** - ⌃ ⌘ V searchable history for text, images, and files;
  honors password-manager concealed types, and any app can be excluded
- **Window Manager** - drag a window to a screen edge or corner to snap it, or use
  shortcuts for halves, quadrants, thirds, maximize, and restore, with configurable
  padding between tiles
- **System Monitor** - per-process CPU, memory, and network with an app-grouped
  process list
- **Disk** - a cleaner that labels everything by what it costs to get back and
  reports what it really freed, a breakdown of what's on the disk including what
  can't be seen, a largest items list, and a free space history that warns you
  when the disk runs low or fills up fast
- **Keyboard Cleaning** - block keyboard input while you wipe the keys
- **Prevent Sleep** - one toggle to keep the Mac awake

Settings (⌘ ,) cover launch-at-login, tile padding, recordable shortcuts,
clipboard retention and exclusions, and more.

## Requirements

- macOS 15 (Sequoia) or later
- Distributed outside the Mac App Store (the features need Accessibility and
  CGEvent taps, which the App Sandbox forbids)

## Building

This project uses [XcodeGen](https://github.com/yonaskolb/XcodeGen) to generate
the Xcode project from `project.yml`.

```sh
brew install xcodegen        # if not already installed
xcodegen generate            # creates OpenMenu.xcodeproj
open OpenMenu.xcodeproj      # then build & run in Xcode

# or from the command line:
xcodebuild -project OpenMenu.xcodeproj -scheme OpenMenu -configuration Debug build
```

No Apple Developer account is needed: builds are ad-hoc signed by default, which
makes macOS ask for **Accessibility** again after each rebuild. To keep the grant,
add your own identity as described in [`Config/Signing.xcconfig`](Config/Signing.xcconfig).

On first launch you'll be asked to grant **Accessibility** (required for the
window switcher and window manager).

## Testing

Each package has its own tests:

```sh
swift test --package-path Packages/WindowManager
```

## Project layout

```
App/                  app shell: status item, menu panel, settings, monitor popup
Packages/
  OpenMenuCore/       shared: permissions, glass styling, display utils
  WindowSwitcher/     ⌘ Tab switcher (event tap, enumeration, panel)
  WindowManager/      drag-to-snap tiling
  Clipboard/          history capture, store, panel
  SystemMonitor/      CPU / memory / disk / network sampling, disk cleaner
Config/               signing defaults
Assets/               source artwork
project.yml           XcodeGen spec
```

## License

[MIT](LICENSE)
