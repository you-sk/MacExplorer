# Issue #15：Windows風キーと設定可能なキーマップ

2026-11-28 JST。PR #21をマージ（`54440d3a6948ab4a27bbcb2930cf1f0fed80d20c`）しIssue #14をクローズした後、`codex/keyboard-commands`を作成した。今回の変更はローカルのみで、push・PR作成・Issue #15のクローズは行っていない。

- [PR #21のマージ証跡](pr-21-merged.json)、[Issue #14のクローズ証跡](issue-14-closed.json)
- [操作仕様・既定キーと範囲](../../../KEYBOARD.md)

## 再現・変更

旧実装の通常Delete→onBackの経路をテスト用に一時復元し、FileTableViewとFileCollectionViewで「戻る」が2回呼ばれる回帰失敗を記録した。その後、修正した経路を戻した。[red-tests.log](red-tests.log)。最終試験は単独Viewの未処理キーをAppKitへ流す構成から、キーマップ検査と実Browser＋Windowの統合検証へ整理した。

- 通常DeleteをTrashへ変更。設定で従来の「戻る」に戻せる。Fn+DeleteとCmd+BackspaceもTrash。完全削除キーは追加しない。
- 14コマンドのID・優先キー・標準別キー・重複/予約キーの検査をFileKeyMapへ集約。日本語設定画面から記録・中断・個別/全体リセット。検証付きJSON保存、不正値は既定へ復帰。
- FileTableView/FileCollectionViewとExplorerWindowを同じBrowserの経路へ接続。入力欄・シート・VO用Control+Optionを奪わず、修飾キーを厳密に照合。
- ツリー上下左右/Enterを明文化。展開だけでは移動せず、選択後もツリーのフォーカスを維持。Tab/Shift+Tabでツリー/一覧、Ctrl+Tab系でタブを巡回。
- 破壊的操作等のキーリピートを無効化。キー設定に合わせて名前変更メニューと操作案内を更新。
- テスト分離のため、FileOperationControllerへEngine/Pasteboard/通知を、WorkspaceへSidebar/セッション保存関数を注入可能にした。本番の既定構成とEngineの安全判断は変更していない。

## 回帰試験

`FileKeyboardTests`4メソッド。既定14操作、通常/Fn/テンキー/矢印フラグ、VO/Shift/Optionの除外、重複・予約キー拒否、標準別キー維持、保存・破損フォールバック、記録中断とリセットを確認。

`KeyboardIntegrationTests`7メソッド（表示別のパラメータを含め12ケース）。UUID付き`explorer-keyboard-*`一時ディレクトリ、専用Pasteboard、模擬Trash、個別Engine/通知、保存しないWorkspaceを使用。ユーザーの実ファイルや一般クリップボードを使用しない。

1. 6表示（特大/大/中/小アイコン、詳細、内容）それぞれで通常Delete→専用Trash→Cmd+Z。日本語を含む内容が復元され、戻る履歴を進めない。
2. キーリピート、入力editor、実シート、VO用修飾キーでファイル操作が始まらない。日本語draftとfixtureの内容を保持。
3. Returnでフォルダを開き、Option矢印で戻る/進む/親へ。F2とCtrl+Shift+Nが正しいシートを開く（変更はキャンセル）。
4. 新しいキー割り当てと旧Delete設定が再起動なしで有効。
5. Cmd+X→Cmd+Vで2件目の移動直前に拒否を注入。成功済み1件だけcutから消費し、失敗分を残す。失敗シートを閉じてCmd+Zし、両元ファイルの内容を保持。
6. 内容表示でCtrl+A/C/V/Zによる複数選択・コピー・取り消し。元と転送先の内容照合、タブ正逆巡回、VO Tab除外。
7. ツリー→は展開だけ、次の→は子を選択。←は親選択/折畳。上下、Tab/Shift+Tab、移動後のフォーカスを検証。

[対象試験](keyboard-tests.log)は11メソッド/16ケース。最終変更後の結果は下記の2つの実行を正とする。

## 最終結果

| 検証 | 結果 |
| --- | --- |
| Core XCTest | 131件中118件成功・13件スキップ。[swift-tests.log](swift-tests.log) |
| 既存App＋FileKeyboardTests | Swift Testing 58件成功（KeyboardIntegrationTestsを別実行）。[swift-tests.log](swift-tests.log) |
| KeyboardIntegrationTests | Swift Testing 7件成功、表示別を含め12ケース。[keyboard-integration-tests.log](keyboard-integration-tests.log) |
| Python配布 | 21件成功。FakeR2、実配信なし。[python-tests.log](python-tests.log) |
| Universal | arm64/x86_64ビルド成功。[build-universal.log](build-universal.log) |
| 最終照合 | 署名、シェル/リソース構文、差分、fixtureのSHA-256。[final-checks.log](final-checks.log) |

この環境では権限を広げたhelperの既存入力イベント試験が終了コード0で途中終了し、制限環境では新規の実シートが接続しなかったため、上記2環境で全件を網羅し、最終サマリーまで確認した。[切り分けとコマンド](runner-notes.md)。最初の途中終了を全件成功とは数えない。CIの構成は維持し、今回は未pushなのでActionsでの確認は未実施。

従来のオプトイン容量不足・専用ボリューム・測定と子プロセス用入口13件はスキップ。SIGKILL試験は通常Coreに含む。Engineの転送処理自体を変更しておらず、今回専用ボリュームを再作成していない。AppKit/view-bridge、Pasteboard sandbox診断と既知のx86_64警告は試験結果と区別する。

## 実画面

macOS 27.0.1 / Apple Silicon。通常アプリとは別bundle IDの`Issue15 Keyboard.app`、DemoData、一時[fixture](gui-fixture.json)を使用。表示ドライブは架空。

- 設定の「ファイル操作キー」が日本語で表示され、説明・操作・状態が画面内に収まることを確認。
- 名前変更をCtrl+Fへ設定し、Deleteの重複割り当てを試すと日本語で拒否、元のCtrl+Fを保持。[画面](gui-key-settings.png)、[AX](gui-key-settings-ax.txt)。
- Homeを選択しRightで展開。Down×2でSourceへ連続移動してもツリーのフォーカスを維持。Rightで展開のみ、RightでFolderへ、LeftでSourceへ、Tabで一覧へ移動。
- a.txtを選択してCtrl+Fで日本語の名前変更シートを開き、Escでキャンセル。
- 通常Delete（BackSpaceキーイベント）でa.txtをゴミ箱へ移し、パスはSourceのまま、2件・完了表示を確認。[Trash後AX](gui-trash-ax.txt)。Cmd+Zでa.txtが戻り、3件・取り消し完了を確認。[復元画面](gui-undo.png)、[復元AX](gui-undo-ax.txt)。
- テスト用キー設定を全体リセットしてF2の案内へ戻した。専用アプリへ終了操作を送った。内容と構造は元fixtureのSHA-256一覧と照合してから、今回所有する一時データとテスト用.appのみ片付けた。

CUAは初回に期限切れcontinuationとなり、リセット後に接続した。ファイル一覧の古いAX IDが無効になった箇所は、最新画面を確認して座標で操作した。これらはアプリ機能の成功とは別の操作ツール上の事象。

JIS/US各物理キーボード・Fn設定の全組み合わせ、今回のVO実音声・専用カーソル、Intel実機、最小対応OSのGUIは未検証。合成イベントと代表GUIの成功から全組み合わせの対応を断言しない。
