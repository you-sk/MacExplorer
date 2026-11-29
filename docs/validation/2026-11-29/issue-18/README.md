# Issue #18：ツリー・ペイン幅・列設定の保存

2026-11-29 JST。PR #24のActions成功とhead `090cb2e`を確認してマージ（`b369a3d37b67544aaecea33470e616e157bef9f4`）。Issue #17のCLOSEDを確認後、同commitから`codex/persistent-view-settings`を作成した。

[マージ証跡](pr-24-merged.json)、[Issue #17クローズ](issue-17-closed.json)、[Issue #18要件](issue-18.json)、[操作仕様と制限](../../../PERSISTENT-VIEW-SETTINGS.md)。変更はローカルのみで、push・PR作成・Issue #18のクローズは今回行わない。

## 変更と方針

既存WorkspaceSession/PaneSessionを拡張し、ツリー独立状態・サイドバー幅・左右比率・ペイン別の列設定を保存する。既存のタブ/ソート/表示モード/v1移行、AppKit frame autosave、共有の隠し設定を再利用し、別の保存機構を重複させない。

列ヘッダーの右クリックで表示を切り替え、幅/順序はドラッグで変更する。名前は常時表示、作成日時でソート/グループ中は同列を維持、検索専用フォルダ列やコンテンツ表示は用途に合わせて一時的に表示を切り替える。名前列を移動した場合も操作状態の再描画を列識別子で行う。

追加設定の型不正だけで既存タブを捨てない。必須のセッション構造やJSON全体が壊れた場合は既存v1へ、なければ既定セッションへ戻る。列重複/不明ID/幅や比率の異常/不正パス/過長設定を補正する。消失パスは読み込みエラーとして元の場所を保持し、フォルダ作成や親への置き換えはしない。

## 自動検証

新規Core 4件、AppKit 5件。UUID付き`explorer-view-settings-*`/`Explorer.ViewSettingsTests.*`の一時フォルダと専用UserDefaultsドメインを使い、通常アプリの設定や実ファイルに書き込まない。表示モード/隠し設定の操作にも専用AppPreferencesを注入する。

| 対象 | 確認 |
| --- | --- |
| 互換/破損 | 旧v2/旧v1、追加設定だけの破損、JSON/必須構造の破損、1 MiB超過、列重複/未知列/NaN/幅上限、相対/NUL/過長パス |
| ツリー復元 | JSONをファイルにも保存して再読込。新しいコントローラーで、折畳祖先、別枝の潜在展開、選択先を復元し、展開だけでは右一覧を変更しない |
| 幅・列 | 幅287ptと列幅233ptの復元、順序/非表示、左右別列と比率0.6、再表示/左右ペインのオフ→オンでリセットしない、狭い領域への幅補正 |
| 表示連動 | 列メニューで名前を隠せない、作成日時列、Content→Details、検索専用列、保存した隠し設定と一覧/ツリーの整合 |
| 消失パス | パスを作成せずエラー表示、元の一時ファイルは不変。既存SidebarStateTestsの消失/再出現/古い世代/重複枝も回帰 |
| 画面 | 純粋なframe補正で画面外/過大/不正frame、小画面、負座標の別画面を確認。既存AppKit autosaveへの接続はソース確認 |

[対象試験](targeted-resize.log)はCore 4件とAppKit 5件成功。[既存状態/検索との対象回帰](targeted-regression.log)はCore 4件とAppKit 21件成功（狭い画面の追加補正前の記録）。

最初の[targeted.log](targeted.log)は試験コードのCGFloat.nan型推論が曖昧でコンパイル失敗。型を明示し、入れ子#requireの警告も修正した。最終ログの成功と区別する。

## 別プロセスへの復元

同じプロセス内でのデコードだけでなく、[専用fixture](restart-fixture.json)で、書き込み用プロセスを終了した後、別のテストプロセスから専用UserDefaultsを読み込み、新しいAppKit Workspace/Sidebar/Browserを生成した。

```sh
EXPLORER_VIEW_RESTART_ROOT="<専用fixture>" EXPLORER_VIEW_RESTART_PHASE=write NSUnbufferedIO=YES zsh scripts/test.sh --filter ViewSettingsTests.savedSessionRecreatesExpandedSiblingCollapsedSelectionWidthsAndColumns
EXPLORER_VIEW_RESTART_ROOT="<同じfixture>" EXPLORER_VIEW_RESTART_PHASE=read NSUnbufferedIO=YES zsh scripts/test.sh --filter ViewSettingsTests.savedSessionRecreatesExpandedSiblingCollapsedSelectionWidthsAndColumns
```

各コマンドは通常のmacOS実行権限で実施。[書込](restart-write.log)・[読込](restart-read.log)で異なるPIDを確認し、同じ幅289pt・列幅246pt/順序/非表示・潜在展開・選択先・隠し設定が復元された。専用ドメインは読み取り側の終了時に削除する。制限環境ではUserDefaults.synchronizeが拒否されたため、[失敗ログ](restart-sandbox.log)を保存し、通常権限で再実行した。拒否を保存成功に数えていない。

これは別プロセスでのモデル/実コンポーネントのコールド復元検証であり、MacExplorer全体をGUIで終了・再起動した目視確認ではない。ディスプレイ実抜き差し、Intel実機、VoiceOver実音声も今回未確認。現在動いている通常アプリは操作していない。

## 最終回帰結果

| 対象 | 結果・証跡 |
| --- | --- |
| Core XCTest | 154件中139件成功、15件skip、失敗なし。[swift-tests.log](swift-tests.log) |
| App Swift Testing | 68件成功＋実シート用キー統合7件成功（計75件、2環境）。[swift-tests.log](swift-tests.log)、[keyboard-integration-tests.log](keyboard-integration-tests.log) |
| Python | 21件成功。模擬サーバーのみで実配信なし。[python-tests.log](python-tests.log) |
| 別プロセス復元 | 書き込み/読み込み各1件成功。[write](restart-write.log)、[read](restart-read.log)、[PID/内容照合と片付け](restart-verification.json) |

キー統合は既知のホスト制約のため通常macOS実行権限で分離し、その他は制限環境で実行した。全Appを単一commandで実行したと報告しない。15skipは従来の専用volume/容量/子プロセス入口/性能opt-inで、今回の設定テストの未実行ではない。通常のSIGKILL試験はCore全体に含む。Issue #17の大規模性能測定は今回繰り返していないが、そのAppKit応答性試験を含む既存回帰は通過した。

画面構成変更による補正と、ユーザーが画面間を通常ドラッグする操作を分け、後者は大きさが超過した場合だけ補正する。フルスクリーン中のframeはAppKitに任せ、退出後に補正する。これらのイベント接続はソース確認であり、実機の画面抜き差しや全画面遷移を今回目視確認したものではない。

別プロセス用fixtureの2つの元ファイルはSHA-256一致を確認後に削除した。専用設定はキーが空であることを`defaults read`で確認（このmacOSでは空の`{}`が終了0で返るため、「非0終了でなければ削除失敗」とはみなさない）。他のUserDefaultsドメイン、通常アプリのRecovery、システムTrashは変更していない。

最終確認で左右ペインのオフ→オンにも以前の比率を使うようにし、その回帰を追加した。最終の全体回帰ログにはこの変更を含む。AppKit SDKヘッダーでも列のドラッグ並べ替え/リサイズが既定で有効であることを確認した。

[Universalビルド](build-universal.log)はarm64/x86_64とも成功。[署名・両architecture・リソース/シェル構文・差分検査](final-checks.log)も成功。macOS 27.2 SDKによる既知のx86_64非推奨警告は制限として残る。新規コード由来のコンパイル警告は最終ログに見つからなかった。

[片付け](cleanup.log)で専用fixtureが残っていないことを確認した。開発用.appは`build/MacExplorer.app`へ生成済みで、現在起動中の通常アプリを終了/再起動する操作は行っていない。このブランチのActionsは未実行。
