# Launchpad Classic

The full-screen app launcher that macOS 26 removed, rebuilt as a small native app. It brings back pages, folders and drag-and-drop, and can import your old Launchpad layout.

![Launchpad Classic showing a page of apps](docs/page.png)

This is a new app written from scratch in Swift and AppKit. It contains no Apple code and has no dependencies.

## Features

- **Your old layout, imported.** On first launch it reads the database that macOS 15 and earlier left behind, and restores your pages and folders. It works on a copy, so the original is never changed.
- **Pages.** A 7 × 5 grid. Swipe, use the mouse wheel, or click the dots.
- **Folders.** Drop one app on another to make a folder. Click its title to rename it.
- **Drag and drop.** Rearrange icons, or hold one at the edge of the screen to move it to another page.
- **Search.** Just start typing, then press Return.
- **Full screen.** Your blurred wallpaper fills the screen, menu bar included. The Dock stays usable.
- **Stays up to date.** Newly installed apps are added at the end, and removed ones disappear.
- **English and Polish.**

![An open folder](docs/folder.png)

## Requirements

- macOS 26 or later. It has been tested on macOS 26.7 on an Intel Mac. It is also built for Apple silicon and should run on macOS 27, but neither has been tested yet.
- Xcode 26, only if you want to build it yourself.

## Install

### Download

1. Get `Launchpad.zip` from the [latest release](https://github.com/Koloolexd2/launchpad-classic/releases/latest) and unzip it.
2. Move `Launchpad.app` to your Applications folder and open it.
3. The app is not notarized by Apple, so macOS will probably block it the first time. If you trust it, go to **System Settings → Privacy & Security** and click **Open Anyway**.

Drag Launchpad from Applications to the Dock to keep it one click away.

### Build it yourself

```bash
git clone https://github.com/Koloolexd2/launchpad-classic.git
cd launchpad-classic
zsh build.sh
cp -R build/Launchpad.app /Applications/
open /Applications/Launchpad.app
```

## Controls

| Action | How |
| --- | --- |
| Open or close | Click the app's icon, or press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>L</kbd> |
| Change page | Swipe, mouse wheel, page dots, or <kbd>⌘</kbd><kbd>←</kbd> / <kbd>⌘</kbd><kbd>→</kbd> |
| Select and open | Arrow keys, then <kbd>Return</kbd> |
| Go back or close | <kbd>Esc</kbd>, or click an empty spot |
| Delete an App Store app | Hold <kbd>⌥</kbd> and click its ✕. You are asked before it goes to the Trash |
| Show an app in Finder | Right-click it |
| Open at login, or quit | Right-click an empty spot |

## Differences from the original

- There is no pinch gesture to open it.
- Icons cannot be dragged from it to the Dock.
- The background is a still picture. With a moving or time-of-day wallpaper, it may differ from your desktop.

## Your layout

The layout is saved in `~/Library/Application Support/Launchpad Classic/layout.json`. To start again, and import the old Launchpad layout again if it still exists, quit the app and delete that file.

The app makes no network connections and needs no special permissions.

## Development

```bash
zsh test.sh
```

This runs the model tests, and UI tests that drive the real launcher view in an off-screen window.

| File | Contents |
| --- | --- |
| `Sources/Model.swift` | Finding apps, saving the layout, search, importing the old database |
| `Sources/RootView.swift` | Pages, folders, search, dragging and keyboard control |
| `Sources/IconView.swift` | One icon or folder tile, and the icon cache |
| `Sources/Backdrop.swift` | Blurred wallpaper and the menu bar cover |
| `Sources/main.swift` | App start-up, window and keyboard shortcut |

## Trademarks

Launchpad and macOS are trademarks of Apple Inc. This project is not affiliated with or endorsed by Apple. App icons in the screenshots belong to their owners.
