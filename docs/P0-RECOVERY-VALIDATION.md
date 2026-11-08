# P0: commit後の外部更新と復旧の競合

実施日: 2026-11-08 JST。GitHubへの公開なし。

## 再現と修正

FileOperationEngine.transferはcommit後の例外で、宛先を無条件にTrashへ送るか元パスへ戻していた。同volumeのReplace移動後、宛先を外部更新して例外を注入すると、更新データが元パスへ戻り、宛先は旧データへ差し替わる。新規テストを修正前に実行し失敗を確認した（validation/p0-red.log）。

内部専用のafterTransferCommitクロージャを追加し、実際のファイル操作のcommit直後に別writer相当の書き換え/置換/失敗を同期注入する。公開initializer/APIは変更せず、本番のフックはno-op。タイミング依存のsleepやユーザーファイルは使用しない。

修正内容:

- コピーはstaging、移動は事前に取得したoriginalのsnapshotを公開前の期待状態として保持。
- commit後、別volumeの元データ退避前、およびUndo登録前に宛先を検査。元データ退避・旧宛先退避も既知の期待状態と比較し、現在の外部更新を期待値に取り込まない。
- rollbackの前に宛先と両退避データを検査。どれかが変化・消失していれば復旧を中断し、保全したデータを移動しない。
- 中断エラーに元パス・宛先・退避パスを含め、手動回収可能にする。競合した操作はUndoへ登録しない。バッチ内でそれまで完了した操作の既存Undoは保持。

同volume移動の競合中断では元パスに元データを複製し直さない。最新データは宛先、旧宛先は退避先に残る。コピー/模擬別volume移動では元データも元のパスで保持される。変更がなければ通常のrollbackを実施する。

## 追加テスト

すべてFileOperationTests.fixture()のUUID付きtemporaryDirectoryで実行し、Trashもfixture内へ注入。異volumeはvolumeIDを注入し分岐を再現する。実ディスク切断・OS Trashの試験ではない。

|テスト|ケース・検証|
|---|---|
|testRecoveryPreservesExternallyUpdatedDestination|copy/同volume move/模擬別volume moveの3経路。既存宛先をReplaceし、公開後更新＋例外。最新宛先・旧宛先退避・元データの所在と内容、エラーの回収先、Undo未登録を検証|
|testCommitValidationDoesNotAdoptExternalChangesIntoUndo|同内容の別inodeへのatomic置換、およびフォルダ配下の更新。例外を注入せずエンジン自身の変更検知を確認。Trashが空、元データ保持、Undo未登録|
|testChangedReplacementBackupStopsRecoveryBeforeMovingDestination|旧宛先退避を外部更新後に例外。復旧の部分実行前に止まり、宛先と退避データを両方その場で保持|
|testUnchangedCommittedDestinationStillRollsBack|copy/moveの2経路。外部更新なしの例外では元データ/旧宛先を復元する対照試験|

## 結果

- `zsh scripts/test.sh`: XCTest **94件**、Swift Testing **24件**、計**118件成功**（既存114＋新規4テストメソッド、内部で8シナリオ）。失敗0。
- `zsh scripts/build.sh --universal`: 成功、ローカルad-hoc署名検証も成功。既知のSDK27.2のx86_64非推奨警告あり。
- `git diff --check`: 成功。
- sandbox下AppKitテストに `sandbox_extension_issue_file ... Operation not permitted` の診断が出たがテスト自体は成功。詳細ログを保存。
- 初回修正時はGUI再監査なし。後続の実機確認で通常のReplaceコピー/移動とUndo、外部更新後のUndo拒否・エラーシートを確認済み（[実機記録](P0-GUI-VALIDATION.md)）。commit直後競合は自動回帰テストと区別。

## 残る制約

本修正はチェック時点で検知できた外部更新を保全する。snapshotはmetadata（inode/size/mtime等）の比較で内容ハッシュではなく、同size/mtimeを維持した改変を完全には検出できない。検査とrename/Trashは単一の原子的操作ではないため、その間に継続する非協調writerとのTOCTOU競合を完全に排除したという保証はない。永続journal、電源断復旧、実外部volumeの検証も別のP0項目として残す。
