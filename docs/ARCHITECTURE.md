# アーキテクチャ調査

基準: cf1c4ec、2026-11-08。以下はソースコード確認。実行の証拠はBUILD/FEATURE-AUDITを参照。

## 構成と処理の流れ

`App.swift: ExplorerMain.main → NSApplication → AppDelegate → ExplorerWindowController → WorkspaceViewController`。
Workspaceが共通FolderSidebar、左Browser、任意右Browserを所有する。通常の目標構成はツリー＋Browser1個。ツリーのonNavigateがactiveBrowser.navigateへ接続される。

|責務|主要ファイル・型|今後の変更点|
|---|---|---|
|起動・メニュー・ウィンドウ|Sources/ExplorerApp/App.swift|メニュー翻訳、ウィンドウ保存、ウィンドウキー配送|
|レイアウト・ツリー連動|WorkspaceViewController.swift|単一一覧の基本方針、ツリー幅保存|
|フォルダツリー|FolderSidebar.swift: FolderNode / FolderSidebar|展開集合・選択・同期状態の明示化、再構築時の復元|
|タブ・一覧の状態|BrowserViewController.swift / BrowserTabs.swift|ナビゲーションと操作対象、キーボードフォーカス|
|表形式UI|BrowserViewController.swift / Components.swift: FileTableView|列、Enter、Backspace|
|アイコン表示|IconView.swift: FileCollectionView|表示別に同じキー・選択動作を保証|
|パス入力|Components.swift: PathBar、ExplorerCore/Navigation.swift: FolderPath|不正パス・相対パス処理|
|FS読込|ExplorerCore/FileSystem.swift: FileSystem / FileItem|一覧、symlink、不可読メタデータ|
|履歴|ExplorerCore/Navigation.swift: NavigationHistory|back/forward/parent、最大100件|
|ファイル更新UI|FileOperationController.swift|貼付けとcut残数、競合シート、失敗表示|
|更新エンジン|ExplorerCore/FileOperations.swift: FileOperationEngine actor|安全性修正・障害注入の中心|
|ZIP|ExplorerCore/ZIPArchives.swift|アーカイブ安全性・メタデータ制約|
|ドラッグ|DragSupport.swift / TabDragging.swift|コピー・移動判定、FileOperationControllerへの委譲|
|表示・並び替え|ExplorerCore/Presentation.swift / Grouping.swift / FileSystem.swift、BrowserPresentation.swift|列設定、フォルダ優先、groupとの整合|
|保存|AppPreferences.swift、BrowserTabs.swift: SessionStore、ExplorerCore/WorkspaceSession.swift、FavoriteStore.swift|UserDefaults、Codableセッション・お気に入り|
|キー|App.swift: ExplorerWindow.performKeyEquivalent、BrowserViewController.handleFileShortcut、Components.swift / IconView.swift|ハードコードをアクションマップへ集約|
|グローバル起動キー|GlobalShortcut.swift / SettingsWindowController.swift|既存の変更可能な起動キー。ファイル操作キーの再割当とは別|
|macOS統合|StorageStore、Thumbnails、FileProperties、ExternalApplications、OpenWithMenu|TCC・権限失敗の扱い|
|更新|AppUpdateController.swift、Support/Info.plist|ソースビルドでは自動更新無効。将来フォーク配布時に元配信から分離|

## ツリー状態

FolderNode.childrenはnilが未ロード、loading Taskで非同期列挙する。NSOutlineView自体が現在の開閉状態を保持し、選択イベントからonNavigateを送る。willExpandはloadChildrenのみ。同期操作はsyncingで選択通知の再帰を抑止し、generationとキャンセルで古い結果を破棄する。

ただし独立した永続expandedPathsモデルはない。rebuildはノードを作り直し、favorites/volume変更や隠し表示更新で既存の展開状態を失う。sync(to:)は現在位置の祖先を展開するが、他の開いた枝までは復元しない。折りたたむ枝の配下が選択中の場合にAppKitの選択通知で移動が起こるかは実機境界試験が必要。

## ファイル操作

FileOperationController → actor.perform → 正規化/名前検証/ルート保護 → conflict resolver → snapshot → transfer → OperationReport → UI通知。

同一volume移動はrenamex_np(RENAME_EXCL)、コピー/別volume移動は宛先側stagingへcopyItem後に排他的rename。Replaceは旧宛先をTrashへ退避。別volume移動は元データを元volumeのTrashに保全する。失敗時はrollback前に公開前snapshotと宛先・元データ退避・旧宛先退避を検査する。変更を検出した場合はその場に保全し、回収先をエラーに含める。変更物を新しいUndo期待値として取り込まない。Undoは変更検知と占有先検査を行う。切り取りは成功消費されたsourceだけclipboardから除く。

snapshotはinode/device/size/mtime/permission/link等であり、ハッシュや永続トランザクションログではない。プロセス終了・電源断後の自動復旧は確認できない。詳細な懸念は監査を参照。

## 多言語化とテスト

現在はメニュー、ダイアログ、Coreエラーの英語直書き。Package.swiftに翻訳resourcesの宣言はない。String Catalog等と安定したエラーコードを導入し、UIで翻訳する構成が必要。

Tests/ExplorerCoreTestsはXCTestでファイル操作・履歴・検索・ZIP・保存・表示を検証。Tests/ExplorerAppTestsはSwift Testingを使いAppKitのメニュー、タブhit test、設定、検索、更新等。ファイル操作テストはUUID付きtemporaryDirectoryと注入したTrashディレクトリを使用する。Tests/ReleaseTestsはPython unittest。ツリー展開と選択を実際のマウスイベントで検証する専用UIテストは確認できない。
