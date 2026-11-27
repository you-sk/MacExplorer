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

## 次に着手する変更（確定）

容量不足と転送・復旧失敗時の保全、および失敗後のステータス表示は検証済み。通常ファイルの内容もSHA-256で比較し、サイズと更新日時を維持した書き換えをUndo前に検出する。検査直後の競合と、強制終了後に操作を回収する永続記録は引き続きP0の対象。容量不足の再現手順は[P0-NEXT-SCOPE.md](P0-NEXT-SCOPE.md)を参照。

一般設定に「最後のウインドウを閉じたらExplorerを終了する」を追加した。既定はオフ。オンの場合は最後のウインドウを閉じたときに終了し、Dockの起動中マークが消える。グローバルショートカットはExplorerの起動中に使える。

全ファイル試験はUUID付き専用一時領域に限定。実volume試験は専用のテスト用領域を明示し、ユーザーデータは使わない。完了判定はソース確認/自動テスト/実機観測を別記する。


## 2026-11-27の進捗

未コミットだった安全性修正、日本語化第一弾、終了オプションを再検証し、20331f7でローカルコミットした。専用ボリュームを含むSwiftテスト121件とPythonテスト20件が成功した。

続いて一覧の列見出し、ツールバーのラベルと操作案内、並べ替え・検索オプション、ファイル・フォルダ・ドライブの右クリックメニューを翻訳リソースに接続した。更新されたメニューのテストでは表示文字列と内部の識別子・アクションを検証する。実画面の確認ツールはタイムアウトしたため、今回の追加範囲の目視確認は残っている。

ファイル操作の詳細なエラー・復旧案内、一覧の件数やファイル種類などには英語が残る。公開準備はGITHUB-PREPARATION.md、検証記録はvalidation/2026-11-27を参照。

## 強制終了後の回収（2026-11-27）

操作前の保全コピーと永続記録、起動時案内、新規フォルダへの書き出しを実装した。外部更新のある元パスには自動復元しない。方式、費用、SIGKILL試験の範囲と未検証項目は[CRASH-RECOVERY.md](CRASH-RECOVERY.md)を参照。電源断耐性、実別ボリュームの切断、展開中とコピー途中の強制終了は完了扱いにしない。2026-11-28に復旧画面の日本語表示と書き出しを実機で確認し、元データ不変・出力一致も照合した（[記録](validation/2026-11-28/recovery-ui/README.md)）。
