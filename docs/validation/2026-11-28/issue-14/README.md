# Issue #14：左ツリーの独立状態と再構築後の保持

2026-11-28 JST、macOS 27.0.1 / Apple Silicon。PR #20をマージしIssue #13をクローズした後、`codex/sidebar-independent-state`をマージコミット`bd40dcfedae2c78cda5eb09b6a60252115bf9fcc`から作成した。Issue #14の変更はローカルのみ。push・PR作成・Issue #14のクローズは行っていない。

- [PR #20のマージ証跡](pr-20-merged.json)
- [Issue #13のクローズ証跡](issue-13-closed.json)
- [仕様と実装方針](../../../SIDEBAR-STATE.md)

## 再現と修正

修正前は、Alpha/Nestedを選択してBeta/Childも展開した後にrebuildすると、未選択のBetaが閉じた。専用一時ディレクトリを使う実NSOutlineViewの試験が、その展開状態の期待値で失敗した（[red-tests.log](red-tests.log)）。

SidebarStateに展開集合・選択URL・選択した出現位置を分離した。お気に入りUUID/ボリュームパスと経路のIDで再構築後に照合し、展開・選択を復元する。世代と要求IDで古い列挙・復元結果を除外する。祖先を閉じるとハイライトを外し、右一覧と選択URLを維持する。再展開時には子孫の状態も戻す。同じURLの同期は意図的に閉じた祖先を開かない。

## 自動テスト

`Tests/ExplorerAppTests/SidebarStateTests.swift`。UUID付き`explorer-sidebar-*`一時ディレクトリ、専用NotificationCenter、注入したルート供給・列挙関数を使用する。ユーザーの実ファイル・お気に入り・実ボリュームを変更しない。

1. 未選択の兄弟枝の展開・選択・右側移動先を再構築後も保持し、余分な移動を通知しない。
2. 仮想ルート「このMac」の選択を再構築後も保持。
3. 明示的な別URLへの移動は閉じたセクションを含む経路を表示。
4. 選択子の祖先を閉じ、同じURLのsyncと再構築でも閉じたまま維持。再展開で子孫・選択を復元。
5. お気に入り追加・順序変更で元の出現位置を保持。削除で無関係な祖先を選択しない。
6. 隠し表示切替で選択経路だけを維持し、無関係な隠し枝は非表示。再表示で展開復元。
7. 供給ボリュームルートの除去・再追加で右側URLを変えず状態復元（実アンマウントではない）。
8. 同じURLのお気に入りとボリュームの開閉を独立管理。
9. 選択フォルダの削除・再作成で親への誤選択を防ぎ、復帰時に復元。
10. 遅延した古い移動より最新の選択を優先。
11. 再構築前の古い一覧が消した子を戻さない。
12. 読込中の折畳が遅延応答で取り消されない。

遅延試験は列挙内容を取得した後にゲートで保留し、後続要求を完了させてから古いTaskも解放・awaitして最終状態を検査する。

## 実画面

[fixture](gui-fixture.json)の専用一時フォルダと別bundle IDの`Issue14 Sidebar.app`を使用。既存のDemoDataモードで、通常アプリの設定とお気に入りから分離した。表示ドライブは架空である。

- Home→Alphaを展開しNestedを選択。右一覧はDeepと`right-stays-here.txt`の2件。
- Betaを展開してもNestedの選択と右一覧2件が変わらない。
- Nestedをテスト用アプリのお気に入りに追加・解除し、実際にノードを再構築。Alpha/Betaの展開とNestedの選択、右一覧を維持。
- Nestedも展開してからAlphaを折畳。ツリーに選択表示がなく、右一覧はNestedのまま。折畳中のお気に入り追加・解除による再構築でもAlphaは閉じたまま。
- Alphaを再展開するとNestedの展開と選択、Deepの表示を復元。Betaも開いたまま。[復元画面](gui-restored.png)、[AX](gui-restored-ax.txt)。[折畳画面](gui-collapsed.png)、[AX差分](gui-collapsed-ax.txt)。

GUIの隠し表示ボタンも操作したが、DemoDataのvolatile設定で切替の成立を確認できなかったため、実画面での隠し表示切替は未確認。上記の自動テストでの確認と区別する。最初のCUA接続は継続状態の期限切れで失敗したが、リセット後に再接続して上記操作を完了した。テスト用ピンを解除し、専用アプリへ終了操作を送った。

## 検証結果

- 全Swift：XCTest 131件中118件成功・13件スキップ、Swift Testing 54件成功。[swift-tests.log](swift-tests.log)
- 対象：12ケース成功。[sidebar-tests.log](sidebar-tests.log)
- Python配布：21件成功（FakeR2、実配信なし）。[python-tests.log](python-tests.log)
- Universal arm64/x86_64ビルド成功。[build-universal.log](build-universal.log)
- シェル構文、署名、アーキテクチャ、差分、fixture内容照合：[final-checks.log](final-checks.log)

スキップ13件は従来のオプトイン容量不足・専用ボリューム・測定と子プロセス用入口。今回はファイル操作層を変更しておらず、専用ボリューム異常系を再実行していない。既存のSIGKILL試験は通常の全Swiftに含む。既知のx86_64非推奨・AppKit診断はテスト失敗と区別する。

保持はWorkspace内のメモリ上。再起動永続化はIssue #18、大規模ツリー性能はIssue #17、専用キー操作の拡充はIssue #15。実ボリューム抜去、Intel実機、全OS版でのGUIは未検証。
