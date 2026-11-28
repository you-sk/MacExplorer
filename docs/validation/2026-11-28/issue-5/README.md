# Issue #5：実ボリューム切断・使用不可・OS Trash拒否

2026-11-28 JST。PR #9をマージ（`3ad57ee453fe669bd9a9f53f288af971ad496ef1`）してIssue #4のCLOSEDを確認し、そのmainから `codex/volume-failure-validation` を作成した。Issue #5の変更はローカルのみ。push・PR作成・Issue #5のクローズは行っていない。

## 修正前の再現と修正

[red-volume-tests.log](red-volume-tests.log)では、仮想ボリュームのルートをコピー先にし、一括操作の2件目の進捗通知で通常アンマウントすると、ホスト側に残った同名マウントポイントへ2件目がコピーされ、エンジンが成功を報告した。fixtureだけで再現した。

開始時の実device IDと取得可能なボリュームUUIDを保持し、転送・rollback・Undo・一時出力の後片付けの前後で再検査するよう修正した。OS Trash拒否も元パスと保全先を含む構造化エラーへ包み、読み取り専用エラーを一般のアクセス拒否と区別した。失敗した項目の切り取り状態を消費しないことを実レポートで検査するため、既存の残件計算を副作用のないhelperに分離した。

仕様・制約・再実行手順は[VOLUME-FAILURES.md](../../../VOLUME-FAILURES.md)を参照。

## 試験マトリクス

`VolumeAvailabilityTests`の8メソッド。各ケースでUUID付きfixtureとJournalを使い、照合後にそのデータだけを削除する。

| ケース | 結果 |
| --- | --- |
| 実異ボリュームのコピー/移動、置換あり/なし | ID注入なし。ホストdevice=16777232、イメージdevice=16777239で成功、4パターンともUndo成功。1 MiB入力のSHA-256一致 |
| 一括コピー2件目の前に宛先切断 | 先行1件のみ成功、2件目は停止。ホスト側に転送されない。再接続後、先行出力と両元データのSHA-256一致 |
| 一括移動2件目の前に宛先切断 | 完了1件・消費元1件。2件目は元に残る。切断中Undoは全体を拒否し退避を維持。再接続後の出力もSHA-256一致。再接続後のUndo結果はログに記録 |
| 公開直後に宛先切断 | 成功/切り取り消費を報告しない。元とローカルJournalのsource-0/previous-destinationのハッシュ一致。オフライン中もローカル保全を書き出せる。再接続後、新出力と旧宛先の退避も一致 |
| 元ボリュームを切断し、ホスト側に同名パスと別データを作成 | ホスト側データを元としてコピーしない。別データを改変せず残す。再接続したイメージの元データもハッシュ一致 |
| 宛先ディレクトリmode 0500 | 実OSの書き込み拒否。元と旧宛先を維持、消費/完了なし |
| 宛先が読み取り専用、または存在しない | 実EROFSを含むエラー／不在エラーで停止。元と旧宛先を維持、消費/完了なし |
| 読み取り専用イメージ上の元への実OS Trash呼び出し | 直接Trash／異ボリューム移動／rollback先の外部占有の3ケース。OS拒否後も元と保全のハッシュ一致。通常rollbackは旧宛先復元。外部占有時は占有物を上書きせず、新旧内容の退避とJournalを保持・書き出せる |

実Trash拒否は、`FileOperationEngine.systemTrash`→`FileManager.trashItem`の実呼び出しで得た **NSCocoaErrorDomain 3328、内側NSOSStatusErrorDomain -120 (dirNFErr)**。OSは「ボリュームにはゴミ箱がない」と診断した。読み取り専用を契機とするが、Trash API自体の拒否をEROFSと取り違えない。その他の退避は同じdevice上のテスト用Trashへの移動を注入しており、OS Trash成功の試験とは区別する。

実OSエラー、各SHA-256、device ID、通常切断/再接続コマンドと終了値は[全テストログ](swift-volume-tests.log)の`ACTUAL_OS_TRASH_REFUSAL`、`REAL_CROSS_DEVICE`、`DETACH_*`、`PARTIAL_MOVE`行に記録した。[実レポート](ui-reports.json)も保存した。

App側はそのCore試験の実レポートを読み、英日NSAlertの本文・保全先・正規化後の実パス、失敗ステータス、部分成功1件、切り取り残件1件を検査する。システムクリップボードは変更しない。OSの診断自体はOS言語のまま残す。今回、新規シートのGUI目視確認は行っていない。

## 検証結果

最終の全テストはXCTest 131件中129件成功・子プロセス用入口2件スキップ、Swift Testing 33件成功。専用ボリューム8件と既存の実ENOSPC 2件、実SIGKILL 21シナリオを含む。今回の再接続後のUndoも成功した。Python配布テストはFakeR2で21件成功（実配信なし）。

Universalのarm64/x86_64ビルドとアドホック署名検証も成功。x86_64およびhdiutilの既知の非推奨警告、既存検索テストのsandbox診断は試験失敗と区別した。

結果は以下のログに保存した。

- [全Swiftテスト（専用ボリューム、容量不足、64 MiB測定を有効化）](swift-volume-tests.log)
- [Universalビルド](build-universal.log)
- [Python配布テスト](python-tests.log)
- [署名・アーキテクチャ・リソース構文・差分検査](final-checks.log)
- [専用ボリュームの通常アンマウント](volume-detach.log)

## 対象と後片付け

専用256 MiB APFSイメージは `/private/tmp/explorer-p0-volume.uqc5BH/test.dmg`。UUIDトークン、専用親パス、実device ID差、容量上限をガードし、同イメージの `mount` だけを操作した。再接続前にホスト側のマウント先が空であることも検査する。外部占有はfixtureのみに作成した。物理ディスク、実ファイル、他のマウント、Finder設定は変更せず、force・sudo・セキュリティ機能無効化は使わない。

通常アンマウント後もイメージと所有トークンは確認用に残す。fixture削除後のレポートのパスは検証時の証跡であり、現存する回収先ではない。実際のアプリのRecoveryやTrashを掃除するものではない。

検査とI/Oは原子的ではない。開始前に切断済みのURLの過去の意図、親交換、再帰木内の別マウント、物理抜去・電源断・TCC/ネットワーク特有の拒否は保証しない。今回の結果を全ストレージ障害への完全耐性とは呼ばない。
