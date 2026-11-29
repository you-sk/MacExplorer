# 既存機能監査

2026-11-08、基準cf1c4ec。**実機**=今回生成したARM .appのUIで観測、**テスト**=今回既存テストを実行、**ソース**=実装読解のみ。ソース確認を実機合格と混同しない。

## 実機の観測記録

専用 `/private/tmp/mac-explorer-ui-audit` にAlpha/Nested、Beta、sample.txtを作成。実ファイルへの更新試験は行っていない。

1. .appを `--folder` で起動。タイトルmac-explorer-ui-audit、左Folder tree、右3件の一覧を確認。Alpha/Betaがsample.txtより先に表示。
2. ツリーの同フォルダのExpandアクションでAlpha/Betaが出現。右3件と現在パスは不変。
3. **未選択AlphaのExpandでもNestedが出現するだけで、右3件と選択位置は不変。**
4. Alpha行をクリックするとタイトルAlpha、右一覧Nestedの1件へ切替。選択操作の連動を確認。
5. Alpha選択中に祖先mac-explorer-ui-auditをCollapse。右一覧はAlpha/Nestedのままで移動しなかった。この経路では隠れた選択行のハイライトが消える。
6. Option+Leftで元のフォルダと3件一覧に戻り、Forwardが有効になることを確認。

7. 最終Universal.appをARMで再起動。右一覧のAlphaを選択してReturnを押し、Alpha/Nestedへ移動することを確認。

これはアクセシビリティの展開アクションと行クリックによる確認。すべての開閉矢印クリック、キーボード、スクロール位置、権限状態を網羅していない。

## ナビゲーション

|機能|判定・根拠|残課題|
|---|---|---|
|左階層ツリー|実機確認、FolderSidebar/NSOutlineView|大規模ツリー性能未測定|
|展開/折りたたみ|実機確認、非同期childrenロード|矢印キー経路はソース/AppKit標準動作の確認に留まる|
|選択→右一覧|実機確認、Workspace.sidebar.onNavigate|一覧側から選択同期する境界試験追加|
|展開と選択の分離|上記の展開/祖先collapse実機確認、イベント別実装|永続した独立状態モデルは不足|
|展開状態保持|通常の同一ノードでは保持、rebuildで破棄（ソース）|お気に入り/volume/hidden変更・再起動で復元必要|
|戻る/進む|戻る実機確認。進むはNavigationHistory・キー配送ソース＋履歴テスト|進む実キーは未試験|
|親フォルダ|goUp/parent、Option↑（ソース）|実キー未試験|
|直接パス|PathBar/FolderPath.resolve（ソース・テスト）|入力UI経路は未試験|
|フォルダ優先|FileSort、昇降順ともisNavigable優先。実機でも確認|packageは通常ファイル扱い|
|隠しファイル|AppPreferences.showHidden、Shift+Cmd+.（ソース）|切替時にツリーrebuild|
|タブ|BrowserTabs/BrowserViewController、メニュー（ソース・関連テスト）|新規作成/閉じる実機未試験|
|ツリーキー操作|FolderOutlineViewはNSOutlineView標準、独自Windowsマップなし（ソース）|左右/上下/Tab、キーのフォーカス移動を明文化し試験|

## ファイル操作

以下の「テスト」は主にFileOperationTestsのUUID一時フォルダと注入Trash。OSの実Trash、別の物理volume、実ネットワーク/クラウド上での実測ではない。

|機能|確認範囲|注意点|
|---|---|---|
|コピー|ソース＋KeepBoth/Undoテスト|stagingコピー→排他的commit|
|切り取り/貼り付け|FileOperationControllerソース|消費済みsourceのみcutから除く。実clipboard操作未試験|
|移動|同volumeテスト、別volume戦略はvolumeID注入テスト|実物の外部volumeでの失敗試験は未実施|
|名前変更|rename/大小文字変更/無効名テスト|競合解決・Undoあり|
|ゴミ箱|注入Trashテスト、systemTrash実装確認|OS Trash拒否時UIは実機未確認|
|完全削除|FileOperation列挙にユーザー向け操作なし|不要な破壊経路は追加しない|
|新規フォルダ|既存名拒否/Undoテスト|mkdir withIntermediateDirectories=false|
|複数選択|table/collectionの選択と操作配列（ソース）|実キー・範囲選択未試験|
|ドラッグ&ドロップ|DragSupport、Sidebar、IconView（ソース）|外部Finder/異volume経路未試験|
|同名衝突|Keep Both / Replace / Skip / Cancel、apply-all（ソース＋テスト）|Replaceはフォルダ全体退避、マージしない|
|失敗表示|OperationReport.error → NSAlertシート（ソース）|復旧が止まった場合の回収場所を表示|
|symlink|copy/trash/dangling linkテスト|対象リンク自体を操作。親だけcanonical化。表示ではリンク先がdirなら移動可能|

## 安全性の評価と未解決リスク

既存テストは上書き退避、rollback、変更済みUndo拒否、Undo全体の事前検査、キャンセル済み部分バッチ、同名複数処理、symlinkを含む。直接ユーザーデータを消す機能追加は今回行っていない。

- **P0・今回修正/回帰確認済み**: commit後の外部更新を復旧処理が移動する問題を専用fixtureで再現し、公開前snapshotに基づくcommit後検査と復旧前の全対象検査を追加した。外部更新があれば宛先/退避をその場に保持し回収先を返す。外部更新をUndoの期待値として取り込まない。詳細・残る競合窓は[P0検証記録](P0-RECOVERY-VALIDATION.md)参照。
- **P0・保証の限界**: Snapshotは内容ハッシュではない。同一size/mtimeを維持した内容改変を検出できるとは限らない。Undoが変更物を保護する保証の範囲を明確化する。
- **P0・未対応の復旧モデル**: Undo履歴はメモリ内。強制終了/電源断でstaging・Trash退避と履歴の整合を回復する永続journalは確認できない。故障・容量不足・ネットワーク断での実データ保全は別試験が必要。
- コピー先内容をハッシュ照合してから元データを退避する設計ではない。別volumeの元はTrashに残すが、ディスク障害下の完全性保証は未確認。
- 状態確認から実操作までの競合窓すべてをRENAME_EXCLで解決できるわけではない。親symlink差し替え、権限変化も今後の試験対象。
- 再帰snapshotは大きな木で高コスト。cancelは現在アイテム処理を即座に止めるとは限らない。

## 希望キーとの差分

下表はソース確認。今回の実キー検証はOption+LeftとReturn。ファイル操作キーの多くは**右一覧がフォーカスされている場合**に有効。

|操作|希望|現状|
|---|---|---|
|開く|Enter|表形式のReturnは実機確認。table/collectionのReturn/keypad Enter→openSelected（ソース）|
|名前変更|F2|keyCode120→rename|
|コピー/切り取り/貼付|Cmd+C/X/V|メニュー対応、一覧ではCtrl+C/X/Vも対応|
|削除|Delete|Forward Delete(keyCode117、Fn+Backspace)→Trash。MacキーボードのDelete/Backspace(keyCode51)は**履歴を戻る**。Cmd+BackspaceはメニューでTrash|
|全選択|Cmd+A|メニュー対応、一覧Ctrl+Aも対応|
|新規フォルダ|Ctrl+Shift+N等|Ctrl+Shift+NとCmd+Shift+N対応|
|親|Alt+↑|Option+↑対応、Cmd+↑もメニュー対応|
|戻る/進む|Alt+←/→|Option+←/→対応、Cmd+[/]も対応|

F2はキーボード設定次第でFn+F2が必要。OptionはMac上のAlt相当。Control矢印はMission Control等に使われるため代替にしない。VoiceOver、テキスト入力、シート表示時の競合はフォーカス優先で扱う。キーマップはハードコードで、設定可能なのは別機能のグローバル起動キー。今後command ID単位の再割当と既定Windowsプロファイルを導入する。

## 2026-11-28の現況（初回監査との差分）

上記の初回監査後、通常ファイルのSHA-256検証、操作前保全・永続記録・回収UI、処理途中のSIGKILL試験を追加した。さらにIssue #4の専用ブランチで、コピー元と転送結果の照合、rename/Trash後の再検査、変更物を上書きせず戻す処理、Undo/rollbackの競合検証を追加した。現在の比較項目と限界は[TRANSFER-INTEGRITY.md](TRANSFER-INTEGRITY.md)、検証は[Issue #4記録](validation/2026-11-28/issue-4/README.md)を参照。初回の「ハッシュではない」「journalがない」という記述を現在の実装状態とはみなさない。

## PR #12マージ後の現況（2026-11-28）

Issue #1〜#6は完了・クローズ済み。専用ボリュームの切断/実Trash拒否、日常UIの英日表示、VoiceOverの代表手順の実機手動確認も追加済み。上の初回表は歴史的監査であり、現在の未対応一覧ではない。最新の完了範囲と残課題は[改善計画の現況](IMPLEMENTATION-PLAN.md)を参照。次はアドレス入力の観測の切り分け、左ツリーの独立状態管理、Windows風キーの整備を推奨する。

## Issue #14の追補（2026-11-28）

左ツリーの展開・選択を独立モデル化し、再構築後の兄弟枝と選択の保持、祖先折畳時の右一覧維持を実装した。[現仕様](SIDEBAR-STATE.md)と[検証記録](validation/2026-11-28/issue-14/README.md)を現在の状態とする。本文の過去監査での状態保持の未対応記述は初回調査時点のもの。アプリ再起動をまたぐ保存はIssue #18に残る。

## Issue #15の追補（2026-11-28）

通常Deleteをゴミ箱へ変更し、旧「戻る」動作も設定可能にした。F2等を含む14コマンドの優先キー設定、厳密な修飾キー照合、ツリーの連続矢印操作とTabによるフォーカス移動を実装した。[現仕様](KEYBOARD.md)、[検証記録](validation/2026-11-28/issue-15/README.md)を現在の状態とし、本文中のDelete/Backspaceの旧「戻る」記述とキー設定未対応は初回監査時点のもの。JIS/US/Fnの物理キーボード全組み合わせ、今回のVO実音声再検証は未実施。

## Issue #16の追補（2026-11-29）

保全記録ごとの元/先/日時/状態/論理サイズと、照合済みの書き出し後に限る確認付きTrash整理を追加した。壊れた記録・欠落・権限拒否・外部更新等は未確認/要確認として扱い、成功表示しない。自動削除・完全削除は行わない。[仕様](RECOVERY-STORAGE.md)・[検証](validation/2026-11-29/issue-16/README.md)を現在の状態とし、以前の保全領域に容量表示/整理UIがないとの記述は過去の監査時点のものとする。

## Issue #17の追補（2026-11-29）

4,100項目と64 MiBに上限を置き、列挙/ツリー/検索/転送/保全の時間・process peak RSS・キャンセル待ちとメインActor heartbeatを測定。段階検索、フォルダ専用読取、一時バッファ解放を追加した。AppKit自動試験は1,240項目の一覧と40フォルダで状態保持と非同期ナビゲーションを確認する。初回監査の「大規模ツリー性能未測定」は過去の状態。全サイズ・全媒体への保証ではなく、[測定記録と未確認範囲](validation/2026-11-29/issue-17/README.md)を参照。

## Issue #18の追補（2026-11-29）

ツリーの独立状態、サイドバー幅/左右比率、ペイン別の表示列を既存セッションに保存する。列見出しの右クリックで表示を変更可能。旧設定、破損追加設定、消失パス、隠し設定、画面外frameの補正を自動検証する。[現仕様](PERSISTENT-VIEW-SETTINGS.md)と[検証の範囲](validation/2026-11-29/issue-18/README.md)を参照し、過去の「Issue #18未実装」を現在の状態と混同しない。

## Issue #19の追補（2026-11-29）

開発用成果物の静的検査・展開後照合と、配布用の署名/公証検査を分けた。実ad-hoc候補は配布用検査を通さず、Developer ID等の分岐は模擬テストと区別する。Rosetta上のx86_64 Core 28件成功をIntel実機対応とみなさない。[配布環境の検証表](DISTRIBUTION-VALIDATION.md)に権限/最低OS/NAS/File Provider/実アップグレードの残件を記録する。
