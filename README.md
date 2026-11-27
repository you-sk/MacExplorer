<p align="center">
  <img src="docs/images/app-icon.png" width="96" height="96" alt="MacExplorer folder icon">
</p>

# MacExplorer

This repository contains you-sk’s macOS file manager based on [binaryquest/MacExplorer](https://github.com/binaryquest/MacExplorer). It retains the upstream Git history, MIT license, and third-party notices. Local changes include Japanese interface resources, additional file-operation safety checks, and a preference to quit when the last window closes. This version is under development.

A native macOS file manager for people who like Windows Explorer.

MacExplorer brings familiar tabs, a folder tree, drive overviews, and keyboard shortcuts to the Mac, with native Quick Look, thumbnails, and Finder color tags. Built with Swift and AppKit. Release availability is checked on this repository’s GitHub Releases page.

**Early development · macOS 14+ · MIT licensed**

## Development builds

Build locally using the instructions below. Reviewed artifacts will be provided on [GitHub Releases](https://github.com/you-sk/MacExplorer/releases). Local builds use an ad-hoc signature. The **MacExplorer → View Releases…** menu opens that page. Automatic installation is disabled while independent update signing is being prepared.

![This Mac with drives, storage usage bars, and cloud locations](docs/images/this-mac.png)

*All screenshots use fictional sample files, accounts, and storage figures.*

## What it can do

- **Browse your way:** tabs, tab reordering and detaching into windows, breadcrumbs, a folder tree, pinned favorites, and dual panes.
- **Manage files:** copy, cut, paste, move, rename, new folders, Trash, ZIP compression and extraction, conflict handling, and undo. Drag files between folders, tabs, and panes. Open native Get Info with **Properties**.
- **Find things:** search filenames in a folder or its subfolders, highlight matches, and click a result's folder path to open it with the file selected.
- **Choose a view:** details, content, and multiple icon sizes; sort and group independently; preview files with Quick Look.
- **See your storage:** local and external drives, mounted network shares, and locally available cloud folders, including Google Drive.
- **Make it yours:** Finder color tags, light/dark appearance, startup and browsing preferences, optional launch at login, and a configurable global shortcut (⌘E by default).
- **Use your favorite apps:** choose a registered application from **Open With**, open folders in your preferred terminal, and text/code/configuration files in your chosen editor. The context menu groups common file actions into a compact icon row.

## A closer look

Search results show the containing folder, modification date, size, and matching text.

![Search results with highlighted matches and clickable folder paths](docs/images/search.png)

Two panes make it easy to work across folders, with independent tabs and views.

![Dual panes showing color-tagged folders and image thumbnails](docs/images/dual-pane.png)

## Build and run

You need **macOS 14 or later** and a **Swift 6 toolchain** from Xcode or Xcode Command Line Tools.

```sh
git clone https://github.com/you-sk/MacExplorer.git
cd MacExplorer
zsh scripts/build.sh
open build/MacExplorer.app
```

The build script creates `build/MacExplorer.app`, generates its icon, embeds Sparkle, and applies a local ad-hoc signature. Automatic installation is disabled. The app identifier is `io.github.you-sk.MacExplorer`.

The app appears as **Explorer** in macOS. Open **Explorer → Settings…** to change the global shortcut, appearance, startup behavior, and browsing defaults. The global shortcut works while Explorer is running, including when its last window is closed; it can be changed or disabled if it conflicts with another app.

In **Settings → Applications**, choose your terminal and text editor. The defaults are macOS Terminal and TextEdit; installed alternatives such as iTerm2, Warp, Visual Studio Code, Sublime Text, and Zed appear automatically. **Choose Application…** lets you select another app. A custom terminal must accept folder URLs through macOS’s standard Open mechanism.

Right-click a folder, sidebar location, or drive to open a terminal there; right-click empty folder space to use the current folder. For a selected file, the terminal opens its containing folder. Text files—including JSON, YAML, scripts, and dotfiles—offer **Open with [editor]**; other regular files offer **Open as Text with [editor]**. These preferences do not change macOS file associations or normal double-click behavior.

**Open With** lists applications macOS registers for the selected files, with the shared default first. For multiple files, it lists apps that handle every selected file; **Other…** lets you choose an application manually. This opens the files once without changing their default app.

**Compress to ZIP** creates `name.zip` for one item or `Archive.zip` for multiple items in the current folder. In recursive search, it uses the first selected item's containing folder and preserves relative paths so identically named files from different folders remain distinct. **Extract All…** lets you choose a parent folder, then unpacks into a folder named after the ZIP. Existing destinations offer Keep Both, Replace, Skip, or Cancel; Replace sends the old destination to Trash. Both operations support cancellation and Undo, which refuses to remove output edited since the operation. ZIPs contain standard file contents, folders, and symlinks; Finder tags, extended attributes, resource forks, and password-protected archives are not supported. Download quarantine is preserved on extracted contents.

**Properties** (⌘I) opens Finder's native Get Info window for selected items, drives, sidebar folders, or the current folder. macOS may ask you to allow Explorer to control Finder the first time. If denied, you can enable it later in **System Settings → Privacy & Security → Automation**.

## Handy shortcuts

| Action | Shortcut |
| --- | --- |
| Bring Explorer forward | ⌘E (configurable) |
| Settings | ⌘, |
| New / close tab | ⌘T / ⌘W |
| Go to a path | ⌘L |
| Search / search subfolders | ⌘F / ⇧⌘F |
| Toggle dual panes / switch pane | ⇧⌘D / F6 |
| Quick Look | Space |
| Properties / native Get Info | ⌘I |
| Rename | F2 |
| Copy / cut / paste / undo | ⌘C / ⌘X / ⌘V / ⌘Z |
| New folder | ⇧⌘N |

Windows-style Ctrl+C/X/V/Z also work when the file list has focus.

## Current scope

MacExplorer is a standalone file manager. macOS still uses Finder for system integrations. Search currently matches filenames rather than file contents. Cloud folders come from providers already installed on your Mac; MacExplorer does not sign into cloud accounts or provide its own sync engine.

This is an early project under active development. Bug reports and small, focused pull requests are welcome—please include your macOS version and steps to reproduce. Use sample data in screenshots and reports.

## Development

```sh
zsh scripts/test.sh
```

`Sources/ExplorerCore` contains navigation, search, storage models, and file operations. `Sources/ExplorerApp` contains the native interface and macOS integrations. `Tests` covers the core behavior and AppKit interactions.

To create safe screenshots of your own, see [the demo guide](docs/SCREENSHOTS.md).

## Releases and updates

The manually triggered packaging workflow runs tests, produces a universal development ZIP with checksums, and stores it as a GitHub Actions artifact. Maintainers can review that artifact before publishing a GitHub Release. See [release preparation](docs/RELEASING.md).

Sparkle and its bundled components retain their [third-party licenses](Support/Licenses/Sparkle.txt).

## License

[MIT](LICENSE). Free to use, modify, and distribute, including commercially.

MacExplorer is an independent project, inspired by Windows Explorer and built for macOS. It is not affiliated with Microsoft or Apple.
