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

FolderNode.childrenはnilが未ロード、loading Taskで非同期列挙する。`SidebarState.swift`が展開集合・選択URL・選択した枝を別管理する。`SidebarNodeID`はお気に入りUUID/ボリュームパスと標準化した経路を組み合わせ、再構築で新しいノードになっても状態を復元する。同じURLの異なる出現位置も区別する。

`FolderSidebar`のrebuild/scheduleRestoreは世代・要求IDで古い結果を除外する。展開イベントは状態だけを更新し、選択イベントだけがonNavigateを送る。祖先折畳で選択子が見えなくなっても右一覧を維持し、ハイライトのみ外す。再展開で子孫状態を復元する。同じURLのsyncは閉じた祖先を開かず、新規URLへのsyncは経路を表示する。`SidebarSources.swift`はルート供給を分離し、テストでは一時データと専用通知センターを注入する。

Issue #18で既存WorkspaceSessionへ独立状態の永続化を追加した（[現仕様](PERSISTENT-VIEW-SETTINGS.md)）。詳細は[SIDEBAR-STATE.md](SIDEBAR-STATE.md)、実画面と自動テストの範囲は[検証記録](validation/2026-11-28/issue-14/README.md)を参照。

## ファイル操作

FileOperationController → actor.perform → 正規化/名前検証/ルート保護 → conflict resolver → snapshot → transfer → OperationReport → UI通知。

同一volume移動はrenamex_np(RENAME_EXCL)、コピー/別volume移動は宛先側stagingへcopyItem後に排他的rename。Replaceは旧宛先をTrashへ退避。別volume移動は元データを元volumeのTrashに保全する。失敗時はrollback前に公開前snapshotと宛先・元データ退避・旧宛先退避を検査する。変更を検出した場合はその場に保全し、回収先をエラーに含める。変更物を新しいUndo期待値として取り込まない。Undoは変更検知と占有先検査を行う。切り取りは成功消費されたsourceだけclipboardから除く。

snapshotはinode/device/size/mtime/permission/link等であり、ハッシュや永続トランザクションログではない。プロセス終了・電源断後の自動復旧は確認できない。詳細な懸念は監査を参照。

## 多言語化とテスト

現在はメニュー、ダイアログ、Coreエラーの英語直書き。Package.swiftに翻訳resourcesの宣言はない。String Catalog等と安定したエラーコードを導入し、UIで翻訳する構成が必要。

Tests/ExplorerCoreTestsはXCTestでファイル操作・履歴・検索・ZIP・保存・表示を検証。Tests/ExplorerAppTestsはSwift Testingを使いAppKitのメニュー、タブhit test、設定、検索、更新等。ファイル操作テストはUUID付きtemporaryDirectoryと注入したTrashディレクトリを使用する。Tests/ReleaseTestsはPython unittest。SidebarStateTestsは実NSOutlineViewに専用一時データと遅延列挙を注入し、展開・選択・再構築・古い応答を検証する。ツリーのGUI操作は検証記録に別記し、全イベントの自動UI試験とは区別する。

## Issue #15：キー操作の層

`FileKeyMap.swift`が14コマンドID・優先キー・標準別キー・予約/重複検査を持ち、`AppPreferences.fileKeyMap`が検証付きでJSONを保存する。`FileKeyboardSettings.swift`はローカルのキー記録とリセットの日本語UI。起動用GlobalShortcutとは独立する。`ExplorerWindow`が一覧/ツリー/入力/シートの文脈を確認し、`BrowserViewController.handleFileShortcut`→`performKeyboardCommand`→既存ファイル操作へ送る。FileTableView/FileCollectionViewも同じ経路を使う。

`FolderOutlineView`は修飾なしの上下左右/EnterのみSidebarへ送り、Workspaceはツリー選択後のフォーカスを維持する。Tab/Shift+Tabは閲覧面間、Ctrl+Tabはタブ間で処理する。厳密な修飾照合でVOのControl+Optionを除外。入力中とシート中はファイル操作メニューも無効にする。

安全判断は既存Engineを維持。FileOperationControllerのengine/Pasteboard/通知、WorkspaceのSidebar/セッション保存関数、Browserの操作Controllerを注入可能にし、キー統合試験からユーザーのファイル・一般クリップボード・保存セッションを分離する。既定の本番構成は共有Engine・一般Pasteboard・標準通知・SessionStoreのまま。[仕様](KEYBOARD.md)と[試験環境の制約](validation/2026-11-28/issue-15/runner-notes.md)を参照。

## Issue #16：保全領域の確認と整理

`RecoveryStorage.swift`は記録ごとの読み取り専用検査、論理使用量、選択した1記録の新規フォルダ書き出しと照合、証跡付きTrash移動を担当する。`ExportReceipt`は元/書き出し側のSHA-256を含む構造・identity snapshotと照合済みmetadataを保持し、外部から生成できず永続化しない。古い一括RecoveryJournal.export APIは互換性のため維持し、manifest読取を共通化した。

`RecoveryStorageController.swift`は親ウインドウのシートとして一覧・詳細・容量・状態・書き出し/確認付き整理を表示する。`RecoveryStoragePresentation.swift`は英日文言、状態名、キャンセル既定の確認ダイアログ。`RecoveryUI`は起動時/メニューからシートを保持し、DemoDataでは専用rootへ分離する。エラー行の旧確認を無効化し、長いエラー全文はスクロールできる詳細にも表示する。

`FileOperationController.begin/endRecoveryWork`は既存のbusy状態を用いてアプリ内の通常操作と排他し、検査中のEscを取り消し成功とは扱わない。OS同期I/Oの中断機能は追加しない。失敗時は元・出力・Trashを削除/上書きせず場所を報告する。[仕様](RECOVERY-STORAGE.md)・[検証](validation/2026-11-29/issue-16/README.md)を参照。

## Issue #17：列挙と安全検査のメモリ寿命

`FileSystem.DirectoryReader`が浅い段階列挙を共有し、通常一覧は配列化、DirectorySearchは直接消費してバッチ送信する。ツリーは`listFolders`で非フォルダの詳細読取を避け、キャンセルをdetached workerへ伝播する。FileOperations/RecoveryStorageはチャンクとノード単位でautoreleasepoolを閉じ、照合に必要なsnapshotだけを保持する。変更前の元/既存先snapshotはキャンセル可能、変更後やrollback/Undoは検査を完遂する。[測定手順と限界](PERFORMANCE.md)。

## Issue #18：既存セッションへの表示設定追加

`ViewSettings.swift`が列・ツリーのCodable DTOと上限補正を定義する。WorkspaceSession/PaneSessionのoptionalフィールドとして保存し、型が壊れた追加設定はタブ復元から分離する。FolderSidebarはSidebarStateとの変換だけを行い、状態変更をWorkspaceへ通知する。WorkspaceViewControllerはsplitの保存/初回復元、BrowserColumnsはペインの列幅・順序・可視性とヘッダーメニューを担当する。WindowPlacementは既存AppKit frame autosaveの復元後と画面変更時の補正を扱う。隠し設定はAppPreferencesの既存値を再利用する。[仕様と制限](PERSISTENT-VIEW-SETTINGS.md)。

## Issue #19：ローカル配布準備の検査層

`release.sh`が既存Universal生成と`prepare_development.py`を接続する。`inspect_app.py`はbundle/全Mach-O/最低OS/署名/ライセンス/更新無効を検査し、配布モードだけDeveloper ID/team/runtime/timestamp/entitlements/ticket/Gatekeeperを要求する。`prepare_development.py`は新規stagingでコピー/ZIP化/展開/manifest照合を行い、旧成果物を置換せず開発用reportを作る。両者はAppleへの送信や更新有効化を行わない。Python unitはnative tool呼び出しを注入し、opt-in実梱包試験は専用一時領域を使う。[配布準備](RELEASING.md)と[環境別の未確認範囲](DISTRIBUTION-VALIDATION.md)を参照。
