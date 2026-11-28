# Issue #13：Cmd+Lのパス入力を維持する

2026-11-28 JST。残課題7件をIssue #13〜#19へ登録した（[一覧](created-issues.json)）。`codex/fix-path-input-focus`でIssue #13を調査・修正した。本作業のアプリ変更は未push、PR未作成で、Issue #13は開いたまま。計画整理のローカルコミット`89cddde`を引き継いでいる。

## 再現と原因

修正前のGUIでCmd+Lと鉛筆ボタンの両方から入力欄が消えることを観測した。単体のPathBar＋実NSWindowでも、通常ブラウザを含む構成でも、新規テストが入力欄の可視性で失敗した（[red-tests.log](red-tests.log)）。VoiceOverや外部操作ツールだけの問題ではない。

`beginEditing()`は`window.makeFirstResponder(field)`で編集を開始した直後、`field.selectText(nil)`でも編集を開始していた。[一時的な診断ログ](focus-trace.log)では、makeFirstResponderの後は可視、selectTextの内部で`controlTextDidEndEditing`がmovement=0で呼ばれ、そのdelegateが`update()`により入力欄を隠し、selectText後はhidden=trueになっていた。診断printは最終ソースに残していない。

## 修正

`Sources/ExplorerApp/Components.swift`のPathBar.beginEditingだけを局所変更した。

- `selectText(nil)`で編集開始と全文選択を一度に行い、先行するmakeFirstResponderを削除。
- 既に同じ入力欄のeditorがフォーカス中なら、そのeditorの全文を選択する。編集中の文字列を現在パスで上書きせず、編集を再開始しない。

パス解決・移動・検索・履歴・ファイル操作層・VoiceOver設定の恒久的変更はしない。背景のあらゆる表示再構築に対する編集状態保存や、新しい無効パス処理の設計まで拡張するものではない。

## 回帰テスト

`Tests/ExplorerAppTests/PathInputTests.swift`に5メソッド、通常/検索のパラメータを含む6ケースを追加した。

1. 初回編集で入力欄が可視、実editorがfirst responder、現在パスを全文選択。
2. 編集ボタンから開始し、編集中に再度開始しても日本語・%@・%を含むdraftと全文選択を保持。
3. Escの実キーイベントで移動コールバックを呼ばず閉じ、再入力可能。
4. Returnの実キーイベントで全文を一度だけコールバックへ渡す。親側が表示更新した後は入力欄を閉じる。
5. BrowserViewController＋ExplorerWindowの通常表示と検索表示で編集を維持し、日本語 %@ 100%の既存fixtureへEnterで移動、検索を終了。

テストはウインドウと入力editorを実際に使う。ブラウザ統合試験は専用fixtureとヘッダーを実ExplorerWindowに配置し、実ユーザー領域を列挙するWorkspace/Sidebarは生成しない。初期の全Workspace試験はシステムのLaunchServices/サイドバー列挙で待機したため、今回のテストヘルパーのみ通常終了し、この限定した構成へ直した。アプリ本体のサイドバーや待機時間を変更していない。完全なWorkspaceでの経路はGUIで別途確認した。

## 結果

| 検証 | 結果・証跡 |
| --- | --- |
| 対象回帰テスト | 5メソッド/6ケース成功。[path-tests.log](path-tests.log) |
| 全Swiftテスト | XCTest 131件中118件成功・13件スキップ、Swift Testing 42件成功。[swift-tests.log](swift-tests.log) |
| Python配布テスト | 21件成功。FakeR2使用、実配信なし。[python-tests.log](python-tests.log) |
| Universalビルド | arm64/x86_64生成。[build-universal.log](build-universal.log) |
| 実画面 | 通常/検索、鉛筆/Cmd+L、再Cmd+L、Enter/Esc、日本語/記号、存在しないパスと履歴復帰。VoiceOverオン/オフ両方で可視性と入力を確認。[GUI記録](gui-review.md) |
| 最終確認 | 署名、リソース・シェル構文、差分、fixture内容照合。[final-checks.log](final-checks.log) |

スキップ13件は子プロセス用入口2件、実容量不足2件、64 MiB測定1件、専用ボリューム切断等8件。今回はファイル操作エンジンを変更しておらず、ボリューム異常系は再実行していない。通常の実SIGKILL 21シナリオは全Swiftテストに含む。

macOS 27.0.1 / Apple Siliconでのローカル結果。既知のx86_64非推奨警告、AppKit view-bridge/検索sandbox等の診断は成功/失敗と区別する。全OS版・全入力方式・全表示更新との組み合わせを検証したという保証ではない。

## PR #20のCI追補

初回CIで既存メニュー試験の監視開始通知との競合が表面化し、静的fixtureの読み込み条件を安定させた。アプリ本体の変更は追加していない。[詳細](ci-follow-up.md)、[対象試験](context-menu-tests.log)を参照。全Swiftログは追補後の最終ローカル実行に更新した。
