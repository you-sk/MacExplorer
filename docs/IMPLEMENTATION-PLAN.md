# 改善計画

2026-11-08。初回作業は監査・ビルドのみ。続くP0作業でcommit後更新/復旧の検査と専用回帰テストを追加済み（P0-RECOVERY-VALIDATION.md）。以下は残る計画を含む。難易度: 小=局所変更、中=複数UI/状態、大=データ保全や横断設計。安全性の合格を先に確立し、その後操作・翻訳を進める。

|優先|項目・完了条件|難易度|変更対象|依存|テスト方針|
|---|---|---|---|---|---|
|P0（一部完了）|commit後のrollbackが外部変更を巻き戻さない。復旧対象のidentity/content確認、保全先と中断理由を返す|大|ExplorerCore/FileOperations.swift、FileOperationTests|最初に故障注入ポイントを設計|commit後改変/削除/権限拒否、rollback失敗。全元/先/退避の内容を比較|
|P0|コピー・移動・Undoの内容検証の保証範囲を定義。同size/mtime改変時に保護|大|Snapshot/transfer/undo|上記rollback仕様|同size/mtime改変、symlink交換、部分コピー。誤ったUndoで更新物を破棄しない|
|P0|途中終了時のstaging/Trash復旧。journal候補と起動時回収確認|大|FileOperationEngine、新規RecoveryStore、App起動|transaction状態と所有する一時物の定義|専用一時volumeで各段階強制終了、再起動。ユーザー既存物を自動削除しない|
|P0|エラー・上書き・部分成功表示を一貫化|中|FileOperationController、OperationReport、DragSupport|上記エラー型|4競合選択/apply-all、失敗後cut残数、復旧パス、シートキャンセル|
|P0|実volumeの容量不足/切断/Trash不可を検証|中|FileOperationTests、検証手順|安全な専用テストvolume|コピー元維持、宛先旧内容復元、破壊的ケースはfixtureのみ|
|P1|expandedPathsとselectedURLを独立モデル化。展開ではnavigateを呼ばない|中|FolderSidebar、WorkspaceViewController|P0基準合格|未選択枝Expand、選択子の祖先Collapse、連続選択、遅延読込逆転|
|P1|rebuild/隠し設定/volume更新後も展開・選択を復元|中|FolderSidebar.sync/rebuild、状態モデル|上記モデル|兄弟枝保持、消失パス、切断volume、symlinkループ、大規模ツリー|
|P1|履歴・直接入力・親移動と一覧/ツリー同期|中|Navigation、PathBar、BrowserViewController|モデル分離|無効/権限不足パス、file URL、~/相対、日本語名。移動失敗で履歴破損しない|
|P2|command ID中心の変更可能キーマップ|大|App、BrowserViewController、Components、IconView、Settings|P1の選択/フォーカス仕様|入力中・シート中は奪わない、重複設定検出、JIS/US、Fnキー|
|P2|Enter/F2、コピー・切り取り・貼付の統一|中|上記＋FileOperationController|キーマップ、P0|details/icons/content、複数選択、成功/失敗後cut状態|
|P2|Mac DeleteをTrashへ、Option矢印を統一。Backspaceの旧戻る割当整理|中|FileTableView、FileCollectionView、ExplorerWindow|キーマップ|通常Delete/Forward Delete/Cmd+Deleteのイベントを独立検証。全ケース復元可能なfixture|
|P2|ツリー上下左右/Tabフォーカスと選択を明文化|中|FolderOutlineView、FolderSidebar、Workspace|P1モデル|右=展開/子、左=折畳/親、上下=選択、入力中除外|
|P3|英日resourcesとエラーコード、言語切替|大|Package.swift、全UI文言、Core error、Settings|安定したcommand/error ID|日本語/英語起動、再起動切替、長文、省略、VoiceOver、数/日付/パス|
|P3|メニュー・ダイアログ・エラー翻訳を完備|中|App、FileAction、FileOperationController、PathBar等|翻訳基盤|未翻訳キー検出、競合/復旧エラーの意味が一致|
|P4|フォルダ優先（既存）を維持、表示列カスタム|中|FileSort、BrowserPresentation、table|設定schema|昇降順/全列/グループ、日本語自然順、package扱い|
|P4|展開状態・ペイン幅保存、既存window frame autosaveの検証|中|Sidebar状態、SessionStore、ExplorerWindow、Workspace|P1、schema移行|再起動、画面構成変更、範囲外座標、壊れた設定。window.center()と既存autosaveの相互作用も検証|
|P4|隠し表示設定（既存）の整合改善|小|AppPreferences、FolderSidebar|P1|隠し祖先にいる時、切替で無関係の枝が閉じない|
|P5|既存タブ/お気に入りの品質向上|中|BrowserTabs、FavoriteStore、TabDragging|P1/P4|復元、detach、複数window、消失パス|
|P5|パス履歴UIとファイル検索拡充|中|Navigation、BrowserSearch、DirectorySearch|P1/P3|履歴上限、重複、日本語、キャンセル、権限失敗、巨大木|
|P5|その他の利便性|未定|要求ごとに限定|上記完了と利用者評価|ユースケースを決めてから追加。二独立一覧中心へ変更しない|


## 現在の残件と推奨順序（2026-11-28、PR #12マージ後）

PR #12をmainへマージ（`3bf8ca49ed8ef1b7104fab1b1f106a6259d9ffc7`）し、Issue #6はCLOSED。GitHubの未完了Issue・未マージPRはいずれも0件と確認した。以下の残課題はその後Issue #13〜#19として登録した（Issue化前の証跡はremaining-workの記録を参照）。この節を最新の作業順序とし、冒頭の初回計画や過去の検証記録の「未実装」「次回」を現在の残件と混同しない。

### 完了済みの範囲

| 対象 | 完了内容 | 記録 |
| --- | --- | --- |
| Issue #1・#2 / PR #7 | 保全・書き出し・転送先の容量不足/権限拒否、破損/欠落記録、部分成功/失敗表示、安全判断に使う英日文言 | [記録](validation/2026-11-28/issues-1-2/README.md) |
| Issue #3 / PR #8 | 保全/通常コピー/ZIP途中、一括操作とUndo後続を含むSIGKILL→別プロセス回収。既存と合わせ21シナリオ | [記録](validation/2026-11-28/issue-3/README.md) |
| Issue #4 / PR #9 | 転送内容のSHA-256照合、検査直後の外部更新、rename/Trash後の検査、上書きしないrollback/Undo | [記録](validation/2026-11-28/issue-4/README.md)、[保証範囲](TRANSFER-INTEGRITY.md) |
| Issue #5 / PR #10 | 専用APFSで実異ボリューム転送、通常切断、使用不可/読み取り専用、OS Trash拒否。ホスト側マウント跡への誤転送を防止 | [記録](validation/2026-11-28/issue-5/README.md)、[制約](VOLUME-FAILURES.md) |
| Issue #6 / PR #11・#12 | 日常表示・入力・種類・件数・AX文言の英日対応、実画面・長い失敗シート、VoiceOver実音声と代表手順のユーザー手動確認 | [表示検証](validation/2026-11-28/issue-6/README.md)、[VoiceOver追補](validation/2026-11-28/issue-6-voiceover/README.md) |
| Dockでの終了動作 | 最後のウインドウを閉じたら終了する設定は実装済み。既定オフ、オンなら終了して起動中マークが消える | AppPreferences / AppDelegate |

PR #12の[Actions](https://github.com/you-sk/MacExplorer/actions/runs/46146708968)はSwift/Pythonテスト、Universalビルド、シェル検査が成功。専用ボリューム試験はローカルのオプトイン検証であり、通常CI成功と区別する。

### 次に進める順序

| 順序 | 項目・優先区分 | 状態と理由 | 完了条件・検証 | 主な変更対象・依存 |
| --- | --- | --- | --- | --- |
| 1（[#13](https://github.com/you-sk/MacExplorer/issues/13)） | アドレス入力のフォーカス切り分け（P1、不具合候補） | VoiceOver検証中、Cmd+Lで入力欄が維持されない観測があり、オフでも同様。Issue #13の修正前GUIとAppKitテストで再現。makeFirstResponder後のselectTextによる編集終了通知で入力欄が隠れる経路を特定し、専用ブランチで局所修正・回帰/実画面検証済み。PR #20をマージ（`bd40dcf`）、Issue #13はクローズ済み（[記録](validation/2026-11-28/issue-13/README.md)、[マージ証跡](validation/2026-11-28/issue-14/pr-20-merged.json)）。 | Cmd+L/編集ボタン、通常/検索表示、VOオン/オフ、実キー/ツール操作を比較。再現時は入力文字列とフォーカスを維持し、Enter/Esc、無効/日本語パスを回帰確認。ツールだけの問題ならアプリは変更せず記録 | PathBar.beginEditing/update/controlTextDidEndEditing、Browser.editPath/updateSearchControls、ExplorerWindow.makeFirstResponder、Workspace.activatePane。小〜中 |
| 2（[#14](https://github.com/you-sk/MacExplorer/issues/14)） | 左ツリーの展開・選択状態を独立管理（P1、中心課題） | `codex/sidebar-independent-state`で独立モデルと再構築復元を実装。兄弟枝、祖先折畳、隠し設定、供給ルートの消失・復帰、非同期競合を一時データで検証し、代表GUIも確認。PR #21をマージ（`54440d3`）、Issue #14はクローズ済み。[仕様](SIDEBAR-STATE.md)・[記録](validation/2026-11-28/issue-14/README.md) | 未選択枝の展開で右一覧を変えない。お気に入り/隠し設定/ボリューム更新後も存続する枝を復元。非同期読込の逆転や消失項目で選択を誤らない。祖先折畳時の選択表示を仕様化 | FolderSidebar、Workspace同期、状態モデル。中。1のフォーカス問題を切り分けてから |
| 3（[#15](https://github.com/you-sk/MacExplorer/issues/15)） | Windows風キーの統一と設定可能化（P2） | `codex/keyboard-commands`で通常DeleteのTrash既定化と旧動作設定、14コマンドの優先キー編集・保存、ツリー矢印/Tab、入力・シート・VO修飾キー保護を実装。一時データで部分失敗cut/Undoを含む回帰確認。PR #22をマージ（`a0914ac`）、Issue #15はクローズ済み。[仕様](KEYBOARD.md)・[記録](validation/2026-11-28/issue-15/README.md) | 通常DeleteをTrashへ変更する既定/設定を決める。入力欄・シート・VOコマンドを奪わない。ツリー上下左右・Tab、一覧details/icons/content、JIS/US/Fn、部分失敗後cut/Undoをfixtureで検証 | コマンドID/キーマップ、ExplorerWindow、FileTableView、FileCollectionView、FolderOutlineView、設定。中〜大。2のフォーカス/選択仕様に依存 |
| 4（[#16](https://github.com/you-sk/MacExplorer/issues/16)） | 保全領域の容量表示と確認付き整理（安全運用） | `codex/recovery-storage-management`で記録別の容量・状態・元/先/日時、照合付き書き出し、確認付きTrash移動を実装。一時データで破損/欠落/容量不足注入/Trash拒否/外部更新を検証。自動削除なし。PR #23を`6808c20`でマージしIssue #16はCLOSED。[仕様](RECOVERY-STORAGE.md)・[記録](validation/2026-11-29/issue-16/README.md) | 元/先/保全日時/状態/使用量を表示し、新規フォルダへの書き出しを確認できる。壊れた/オフラインの記録を誤って成功扱いしない。整理は対象・確認・失敗時の保全方針を先に決める。自動期限削除は先行させない | RecoveryJournal、RecoveryUI。中〜大。既存P0の保全条件を維持 |
| 5（[#17](https://github.com/you-sk/MacExplorer/issues/17)） | 大量ファイル/大容量の応答性（性能・P1/P4） | `codex/large-directory-performance`で4,100項目/64 MiBの上限付き測定、段階列挙/検索、フォルダ専用読取、ハッシュ/ノード一時メモリの解放、変更前snapshotのキャンセルを実装。安全検査は維持。PR #24を`b369a3d`でマージしIssue #17はCLOSED。[仕様](PERFORMANCE.md)・[検証](validation/2026-11-29/issue-17/README.md) | 上限付きfixtureで列挙/ツリー/検索/転送の時間、メモリ、キャンセル待ちを測定。UIが応答し、途中出力の保全条件を保つ。測定前に検査を省く最適化をしない | FileOperations/snapshot、FolderSidebar、DirectorySearch、表示更新。中 |
| 6（[#18](https://github.com/you-sk/MacExplorer/issues/18)） | 表示と保存設定（P4） | `codex/persistent-view-settings`で既存セッションにツリー独立状態・幅/比率・ペイン別列設定を追加。破損設定の補正と既存frame autosaveの復元/画面内補正を整備。PR #25を`10efd35`でマージしIssue #18はCLOSED。[仕様](PERSISTENT-VIEW-SETTINGS.md)・[記録](validation/2026-11-29/issue-18/README.md) | 再起動、画面変更、破損設定、消失パスで安全な復元。列幅/順序/表示、サイドバー幅、隠し設定の整合を確認 | SessionStore、WorkspaceSession、Sidebarモデル、BrowserPresentation、ExplorerWindow。中。2の状態モデルを再利用 |
| 7（[#19](https://github.com/you-sk/MacExplorer/issues/19)） | 配布準備と対応環境の実測（配布段階） | `codex/distribution-readiness`で開発用/配布用の検査を分離し、梱包/展開照合、既存成果物の保全、CI検査と検証表を整備。Rosetta上のx86_64 Core 28件も補助確認。証明書・実Intel/macOS14・NAS/クラウド・署名済み実アップグレードは未完了。ローカル作業・未push。[準備手順](RELEASING.md)・[検証表](DISTRIBUTION-VALIDATION.md) | 配布対象を決めて動作/権限/回収/アップグレードを確認。一般配布前に署名・公証を用意。自動更新は別の鍵/署名feedと検証後に有効化 | [RELEASING.md](RELEASING.md)、scripts/release/sign、Info.plist、Sparkle設定。所有者の認証準備が必要になる段階で調整 |

既存タブ・お気に入り・検索は利用可能で、未実装機能として一から追加する対象ではない。パス履歴の専用UIや検索条件拡張等のP5は、上記の基本操作が安定してから個別に選定する。左ツリー＋右一覧を主軸とし、2つの独立一覧の拡張を優先しない。

### 安全性の継続課題と対応範囲

Issue #1〜#5を閉じたことは、あらゆる競合/故障に耐えるP0全体の無制限保証ではない。以下は実装済み事項のやり直しと区別して管理する。

- 最終検査とI/Oの間、親ディレクトリ交換、継続書き込みの競合窓は残る。ディレクトリFD等による強化は大きい別課題で、完全排除を約束しない。
- 照合はデータフォーク・構造・リンク・権限等。ACL、全xattr/resource fork/Finderタグ等の完全なメタデータ照合、ZIP変換の意味的同一性は保証範囲外。必要な対象を決めてfixtureで追加検証する。
- 電源断・物理抜去・ストレージ故障、TCC/ネットワーク/提供元固有の障害は未検証。通常アンマウントやSIGKILLを代用した完全耐性とは呼ばない。
- 開始前に切断済みのURLの過去の意図、再帰木内の別マウントの追跡は未対応。再接続でdevice IDが変わればUndoを保守的に拒否する。

これらをすべて解消するまでP1を停止する計画にはしない。現在の制約を維持・明示し、対象用途を広げる際に安全性試験を追加する。データ損失に直結する新しい再現が得られた場合は、上の順序より優先してP0として扱う。

## 既存の方針・完了事項（経緯）

容量不足と転送・復旧失敗時の保全、および失敗後のステータス表示は検証済み。通常ファイルの内容もSHA-256で比較し、サイズと更新日時を維持した書き換えをUndo前に検出する。操作前保全・永続記録・再起動時の回収は実装済み。検査直後の競合と、保全有効時の障害試験の拡充は引き続きP0の対象。容量不足の再現手順は[P0-NEXT-SCOPE.md](P0-NEXT-SCOPE.md)を参照。

一般設定に「最後のウインドウを閉じたらExplorerを終了する」を追加した。既定はオフ。オンの場合は最後のウインドウを閉じたときに終了し、Dockの起動中マークが消える。グローバルショートカットはExplorerの起動中に使える。

全ファイル試験はUUID付き専用一時領域に限定。実volume試験は専用のテスト用領域を明示し、ユーザーデータは使わない。完了判定はソース確認/自動テスト/実機観測を別記する。


## 2026-11-27の進捗

未コミットだった安全性修正、日本語化第一弾、終了オプションを再検証し、20331f7でローカルコミットした。専用ボリュームを含むSwiftテスト121件とPythonテスト20件が成功した。

続いて一覧の列見出し、ツールバーのラベルと操作案内、並べ替え・検索オプション、ファイル・フォルダ・ドライブの右クリックメニューを翻訳リソースに接続した。更新されたメニューのテストでは表示文字列と内部の識別子・アクションを検証する。実画面の確認ツールはタイムアウトしたため、今回の追加範囲の目視確認は残っている。

ファイル操作の詳細なエラー・復旧案内、一覧の件数やファイル種類などには英語が残る。公開準備はGITHUB-PREPARATION.md、検証記録はvalidation/2026-11-27を参照。

## 強制終了後の回収（2026-11-27）

操作前の保全コピーと永続記録、起動時案内、新規フォルダへの書き出しを実装した。外部更新のある元パスには自動復元しない。方式、費用、SIGKILL試験の範囲と未検証項目は[CRASH-RECOVERY.md](CRASH-RECOVERY.md)を参照。電源断耐性、実別ボリュームの切断は保証対象外・未確認として残る。展開中・コピー途中の強制終了については、後続のIssue #3検証で対象の6シナリオを追加した。2026-11-28に復旧画面の日本語表示と書き出しを実機で確認し、元データ不変・出力一致も照合した（[記録](validation/2026-11-28/recovery-ui/README.md)）。
