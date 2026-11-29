<p align="center">
  <img src="docs/images/app-icon.png" width="96" height="96" alt="MacExplorer folder icon">
</p>

# MacExplorer

[日本語](#日本語) · [English](#development-builds)

This repository contains you-sk’s macOS file manager based on [binaryquest/MacExplorer](https://github.com/binaryquest/MacExplorer). It retains the upstream Git history, MIT license, and third-party notices. Local changes include Japanese interface resources, additional file-operation safety checks, and a preference to quit when the last window closes. This version is under development.

A native macOS file manager for people who like Windows Explorer.

MacExplorer brings familiar tabs, a folder tree, drive overviews, and keyboard shortcuts to the Mac, with native Quick Look, thumbnails, and Finder color tags. Built with Swift and AppKit. Release availability is checked on this repository’s GitHub Releases page.

**Early development · macOS 14+ · MIT licensed**

## 日本語

Windowsエクスプローラーに近い操作感を目指す、macOS用の独立したファイルマネージャーです。[binaryquest/MacExplorer](https://github.com/binaryquest/MacExplorer) を基に開発しており、元のGit履歴、MITライセンス、第三者の著作権表示を保持しています。現在は開発中です。

### 主な機能

- 左側のフォルダツリーと右側のファイル一覧、タブ、パンくず、アドレス入力。
- コピー・切り取り・貼り付け・移動・名前変更・ゴミ箱への移動、新規フォルダ、ZIP圧縮・展開、取り消し。
- ファイル名検索、Quick Look、表示形式や並べ替えの変更。
- メニュー、設定、列見出し、ツールバー、右クリック、検索・件数・ファイル種類・入力ダイアログの日本語表示（[表示方針と検証状況](docs/JAPANESE-UI.md)）。すべてのシステム由来のエラーや外部ライブラリの文言が日本語になるわけではありません。

macOSの言語設定に従って表示言語を選びます。アプリ単位で変更する場合は、macOSの「システム設定 → 一般 → 言語と地域 → アプリケーション」でMacExplorerを指定してから、アプリを終了して起動し直してください。

### ビルド・起動

**macOS 14以降、Swift 6に対応したXcodeまたはCommand Line Tools**が必要です。これは宣言上の最低要件で、Intel実機・macOS 14・NAS/クラウドを含む実測状況は[配布候補の検証表](docs/DISTRIBUTION-VALIDATION.md)を参照してください。

```sh
git clone https://github.com/you-sk/MacExplorer.git
cd MacExplorer
zsh scripts/build.sh
open build/MacExplorer.app
```

テストは `zsh scripts/test.sh` で実行できます。詳細は[ビルド手順](docs/BUILD.md)、[アーキテクチャ](docs/ARCHITECTURE.md)、[改善計画](docs/IMPLEMENTATION-PLAN.md)を参照してください。

### 基本操作と設定

| 操作 | キー |
| --- | --- |
| パスを入力 | ⌘L |
| 検索 / サブフォルダも検索 | ⌘F / ⇧⌘F |
| 新規タブ / タブを閉じる | ⌘T / ⌘W |
| 名前変更 | F2 |
| コピー / 切り取り / 貼り付け / 取り消し | ⌘C / ⌘X / ⌘V / ⌘Z |
| 新規フォルダ | ⇧⌘N |
| Quick Look | スペース |
| 設定 | ⌘, |

最後のウィンドウを閉じたときにアプリも終了する設定を用意しています。Dockの黒い丸は実行中を示すため、この設定でウィンドウを閉じた後の常駐をやめられます。Dockに固定されたアイコンや「最近使ったアプリ」の表示はmacOS側の設定です。

### 強制終了後の回収

操作前のデータを専用領域に保全し、未完了の記録があれば起動時に案内します。「ファイル → 保全ファイルの回収…」から新しいフォルダへ書き出し、内容を確認して必要なものを戻せます。現在のファイルを自動上書きしません。保全には追加の空き容量と処理時間が必要です。保全記録ごとの元・先・日時・状態・論理サイズを確認できます。書き出しを内容照合した記録だけ、確認後にゴミ箱へ移動できます。自動削除やゴミ箱を空にする処理は行いません。[保全領域の確認と整理](docs/RECOVERY-STORAGE.md)を参照してください。[対象・制約・検証方法](docs/CRASH-RECOVERY.md)も参照してください。

### 配布・ライセンス

ローカルビルドは開発用のアドホック署名を使用します。配布版の署名・公証と自動更新は準備中です。リリースは[GitHub Releases](https://github.com/you-sk/MacExplorer/releases)で確認できます。Finderの置き換えやmacOSのセキュリティ設定の無効化は必要ありません。

[MITライセンス](LICENSE)の条件に従って利用・改造・再配布できます。第三者ライブラリの表示は[ライセンス一覧](Support/Licenses)を参照してください。

---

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

You need **macOS 14 or later** and a **Swift 6 toolchain** from Xcode or Xcode Command Line Tools. This is the declared minimum; see the [validation matrix](docs/DISTRIBUTION-VALIDATION.md) for actual hardware/OS coverage.

```sh
git clone https://github.com/you-sk/MacExplorer.git
cd MacExplorer
zsh scripts/build.sh
open build/MacExplorer.app
```

The build script creates `build/MacExplorer.app`, generates its icon, embeds Sparkle, and applies a local ad-hoc signature. Automatic installation is disabled. The app identifier is `io.github.you-sk.MacExplorer`.

The app appears as **MacExplorer** in macOS. Open **MacExplorer → Settings…** to change the global shortcut, appearance, startup behavior, and browsing defaults. The global shortcut works while MacExplorer is running, including when its last window is closed; it can be changed or disabled if it conflicts with another app.

In **Settings → Applications**, choose your terminal and text editor. The defaults are macOS Terminal and TextEdit; installed alternatives such as iTerm2, Warp, Visual Studio Code, Sublime Text, and Zed appear automatically. **Choose Application…** lets you select another app. A custom terminal must accept folder URLs through macOS’s standard Open mechanism.

Right-click a folder, sidebar location, or drive to open a terminal there; right-click empty folder space to use the current folder. For a selected file, the terminal opens its containing folder. Text files—including JSON, YAML, scripts, and dotfiles—offer **Open with [editor]**; other regular files offer **Open as Text with [editor]**. These preferences do not change macOS file associations or normal double-click behavior.

**Open With** lists applications macOS registers for the selected files, with the shared default first. For multiple files, it lists apps that handle every selected file; **Other…** lets you choose an application manually. This opens the files once without changing their default app.

**Compress to ZIP** creates `name.zip` for one item or `Archive.zip` for multiple items in the current folder. In recursive search, it uses the first selected item's containing folder and preserves relative paths so identically named files from different folders remain distinct. **Extract All…** lets you choose a parent folder, then unpacks into a folder named after the ZIP. Existing destinations offer Keep Both, Replace, Skip, or Cancel; Replace sends the old destination to Trash. Both operations support cancellation and Undo, which refuses to remove output edited since the operation. ZIPs contain standard file contents, folders, and symlinks; Finder tags, extended attributes, resource forks, and password-protected archives are not supported. Download quarantine is preserved on extracted contents.

**Properties** (⌘I) opens Finder's native Get Info window for selected items, drives, sidebar folders, or the current folder. macOS may ask you to allow MacExplorer to control Finder the first time. If denied, you can enable it later in **System Settings → Privacy & Security → Automation**.

## Interrupted operations

The app keeps private safety copies before supported file operations. On restart, it offers to export retained copies into a new folder; **File → Recovery Files…** opens the same review. Export never overwrites original locations. The review lists each record’s locations, date, state, and logical size. After a verified export, you can explicitly move that record to Trash; the app does not automatically delete records or empty Trash. Safety copies require additional disk space and processing time. See the [storage management guide (Japanese)](docs/RECOVERY-STORAGE.md). This covers process termination, with limits described in the [recovery guide (Japanese)](docs/CRASH-RECOVERY.md).

## Handy shortcuts

| Action | Shortcut |
| --- | --- |
| Bring MacExplorer forward | ⌘E (configurable) |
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

The manually triggered packaging workflow runs tests, produces a development-only universal ZIP with checksums and an extraction verification report, and stores it as a GitHub Actions artifact. Maintainers can review that artifact before publishing a GitHub Release. See [release preparation](docs/RELEASING.md).

Sparkle and its bundled components retain their [third-party licenses](Support/Licenses/Sparkle.txt).

## License

[MIT](LICENSE). Free to use, modify, and distribute, including commercially.

MacExplorer is an independent project, inspired by Windows Explorer and built for macOS. It is not affiliated with Microsoft or Apple.
