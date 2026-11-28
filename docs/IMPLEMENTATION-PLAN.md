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


## 現在の残件と推奨順序（2026-11-28）

Issue #1・#2は専用ブランチ `codex/recovery-failures-ja` で実装・検証し、PR #7をmainへマージ済み。両Issueはクローズ済み。実ENOSPC・権限拒否・破損/欠落記録の保全と日本語エラー、再試行成功を確認した。[検証記録](validation/2026-11-28/issues-1-2/README.md)を参照。以下の順序1・2の作業結果。続いて `codex/crash-mid-operation` で[Issue #3](https://github.com/you-sk/MacExplorer/issues/3)の6シナリオを追加し、別プロセス回収までローカル検証済み（[記録](validation/2026-11-28/issue-3/README.md)）。PR #8をmainへマージし、Issue #3はクローズ済み。続いて `codex/transfer-integrity-races` でIssue #4の転送内容比較・検査直後の競合を実装し、専用fixture・実ENOSPCの回帰試験までローカル検証済み（[記録](validation/2026-11-28/issue-4/README.md)、[保証範囲](TRANSFER-INTEGRITY.md)）。PR #9をmainへマージ（`3ad57ee`）し、Issue #4はクローズ済み。続いて `codex/volume-failure-validation` でIssue #5の実異ボリューム転送・通常切断・読み取り専用/権限拒否・実OS Trash拒否と英日エラーを検証した（[記録](validation/2026-11-28/issue-5/README.md)、[仕様と制約](VOLUME-FAILURES.md)）。PR #10をmainへマージ（`d9bbf4d`）し、Issue #5はクローズ済み。続いて `codex/daily-ui-ja` でIssue #6の日常表示・入力・AX文言を実装し、英日自動テストと実画面確認を実施（[記録](validation/2026-11-28/issue-6/README.md)、[表示方針](JAPANESE-UI.md)）。PR #11をmainへマージ（`ef4c0f4`）済み。続く `codex/voiceover-validation` では、日本語音声が聞こえたとの実機ユーザー回答と、VoiceOverオン時の入力/検索/名前変更のTab順を記録した（[追補](validation/2026-11-28/issue-6-voiceover/README.md)）。発話順・VO専用カーソルの代表操作・入力エラーの手動確認手順を案内し、ユーザーから問題なく意図通りに説明されたとの回答を得た。Issue #6の対象範囲の検証は完了と判断する。GitHub上のIssueは開いたままで、追補はローカルのみ。

この節を最新の作業順序とする。下の初回監査表や過去の検証記録の「未実装」は、各記録の作成時点を示す。内容ハッシュと永続記録を再実装する必要はない。

完了済みは、外部更新検知時のrollback/Undo拒否、同size/mtime改変のSHA-256検出、専用APFSイメージの実ENOSPC、失敗時の完了表示修正、操作前保全・永続記録・新規フォルダへの回収、SIGKILLの15ケース、日本語の復旧正常画面とGUI書き出し。PR #11のActionsも成功（[実行](https://github.com/you-sk/MacExplorer/actions/runs/46127303917)）し、mainはマージ後の `ef4c0f4`。これはP0全体の完了を意味しない。

| 順序 | 分類・残件 | 完了条件・テスト方針 | 主な変更対象 |
| --- | --- | --- | --- |
| 1 | P0：保全を有効にした状態での障害試験 | 保全先の実ENOSPC、保全後の転送先ENOSPC、書き出し先ENOSPC/権限拒否、破損/欠落記録を専用イメージとfixtureで検証。元データ・旧宛先・保全元・外部更新を維持し、途中出力と回収先を明示。エラーシートを実画面で確認 | RecoveryJournal、RecoveryUI、FileOperations、CrashRecoveryTests、TransferVolumeTests |
| 2 | 日本語化：安全判断に使う文言 | 同名競合の「両方残す/置換/スキップ/キャンセル」、フォルダをマージしない説明、失敗/部分成功/中断/完了/進捗、取り消し拒否・回収先案内を英日対応。日本語でもパス・件数・操作ID・安全な既定選択が変わらない。1の失敗試験と併せて目視確認 | FileOperationController、Coreのエラー表現、RecoveryUI、L10n/resources、LocalizationTests、FileOperationStatusTests |
| 3 | P0：強制終了試験の空白 | 保全コピーの途中、通常コピーの途中、ZIP展開の途中、一括操作/Undoの後続段階で実SIGKILL→別プロセス回収。記録にまだ登録されていない部分コピーや未公開stagingを誤って成功扱い/自動削除しない | RecoveryJournal、FileOperations、ZIPArchives、CrashRecoveryTests |
| 4 | P0：検査と実操作の間の競合・転送内容の照合 | コピー元と完成した転送出力の内容を照合する必要性・方法を検討し、元データのTrash退避前に食い違いを検出する回帰試験を追加。検査直後の差し替え/シンボリックリンク交換を決定的に再現し、保全場所を検証。非協調writerとの競合を完全排除した保証は設けない | transfer/undo/snapshot、FileOperationTests |
| 5 | P0：実ボリュームの切断/Trash拒否 | 専用仮想ボリュームのみで、device IDを確認した異ボリューム転送・ボリューム不在/使用不可・OS Trash拒否を可能な範囲で検証。現在のSIGKILLの異ボリュームケースはID注入で、実切断試験ではない。物理ディスク強制切断はしない | FileOperations、TransferVolumeTests、検証手順 |
| 6 | 日本語化：日常表示と入力 | 新規フォルダ/名前変更ダイアログ、検索placeholder/結果見出し/検索状態、読み込み/件数/ファイル種類、サイドバー固定見出し、アクセシビリティ文言。実ファイル名は翻訳しない。複数形・日本語名・長文・英語切替を検証 | FileOperationController、BrowserSearch/Presentation、Components、FolderSidebar、Core表示モデル、resources |
| 7 | 日本語化：仕上げ | 設定/メニュー/右クリックの既存翻訳を各画面で通し確認し、パスが長い失敗シートとVoiceOverも確認。OS由来のエラーと外部ライブラリの文言はアプリ独自文言と区別 | 全UI、LocalizationTests、目視検証記録 |

順序1と3は主に未検証範囲であり、現時点でデータ消失が再現済みという意味ではない。順序4も保証範囲の補強・検証であり、ハッシュ検証そのものが未実装という意味ではない。

保全データの容量表示・確認後の整理、回収記録の読みやすい表示は運用改善として別途扱う。現在はJSONで元の場所を確認し、手動で整理する。自動削除はデータ保全の検証に先行させない。大容量での追加コピー負荷も評価対象だが、安全性を削る高速化は先に行わない。

電源断/ストレージ故障への耐性は現在のSIGKILL対応の保証外。P0完了を名乗る前に対応対象と制約を明示する必要があるが、実機の電源断試験や完全な故障耐性を日本語化着手の前提にはしない。

## 既存の方針・完了事項

容量不足と転送・復旧失敗時の保全、および失敗後のステータス表示は検証済み。通常ファイルの内容もSHA-256で比較し、サイズと更新日時を維持した書き換えをUndo前に検出する。操作前保全・永続記録・再起動時の回収は実装済み。検査直後の競合と、保全有効時の障害試験の拡充は引き続きP0の対象。容量不足の再現手順は[P0-NEXT-SCOPE.md](P0-NEXT-SCOPE.md)を参照。

一般設定に「最後のウインドウを閉じたらExplorerを終了する」を追加した。既定はオフ。オンの場合は最後のウインドウを閉じたときに終了し、Dockの起動中マークが消える。グローバルショートカットはExplorerの起動中に使える。

全ファイル試験はUUID付き専用一時領域に限定。実volume試験は専用のテスト用領域を明示し、ユーザーデータは使わない。完了判定はソース確認/自動テスト/実機観測を別記する。


## 2026-11-27の進捗

未コミットだった安全性修正、日本語化第一弾、終了オプションを再検証し、20331f7でローカルコミットした。専用ボリュームを含むSwiftテスト121件とPythonテスト20件が成功した。

続いて一覧の列見出し、ツールバーのラベルと操作案内、並べ替え・検索オプション、ファイル・フォルダ・ドライブの右クリックメニューを翻訳リソースに接続した。更新されたメニューのテストでは表示文字列と内部の識別子・アクションを検証する。実画面の確認ツールはタイムアウトしたため、今回の追加範囲の目視確認は残っている。

ファイル操作の詳細なエラー・復旧案内、一覧の件数やファイル種類などには英語が残る。公開準備はGITHUB-PREPARATION.md、検証記録はvalidation/2026-11-27を参照。

## 強制終了後の回収（2026-11-27）

操作前の保全コピーと永続記録、起動時案内、新規フォルダへの書き出しを実装した。外部更新のある元パスには自動復元しない。方式、費用、SIGKILL試験の範囲と未検証項目は[CRASH-RECOVERY.md](CRASH-RECOVERY.md)を参照。電源断耐性、実別ボリュームの切断は保証対象外・未確認として残る。展開中・コピー途中の強制終了については、後続のIssue #3検証で対象の6シナリオを追加した。2026-11-28に復旧画面の日本語表示と書き出しを実機で確認し、元データ不変・出力一致も照合した（[記録](validation/2026-11-28/recovery-ui/README.md)）。
