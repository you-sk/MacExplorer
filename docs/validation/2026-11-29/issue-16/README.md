# Issue #16：保全領域の容量表示と確認付き整理

2026-11-29 JST、macOS 27.0.1 / Apple Silicon。PR #22をマージしIssue #15をクローズした後、`a0914ac`から`codex/recovery-storage-management`を作成した。今回の変更はローカルのみ。push・新しいPR・Issue #16のクローズは行っていない。

[PR #22の証跡](pr-22-merged.json)、[Issue #15の証跡](issue-15-closed.json)、[操作仕様と保証範囲](../../../RECOVERY-STORAGE.md)。

## 方針と変更

- 操作・保全日時・状態・論理サイズを一覧にし、元/先/保全先と読み取れる記録情報を詳細に表示。記録ごとに検査し、1件の破損で他の正常記録まで隠さない。
- 欠落・破損・権限拒否・未認識状態は要確認とし、書き出し/整理を有効にしない。容量不明を0と表示しない。元・転送先の利用可否や元への復元完了は断定しない。
- 選択した1記録をUUID付き新規フォルダへ全体コピー。manifestと完成済みコピーだけでなく未記録の部分データも含め、SHA-256/構造/リンク/アクセス権と元データの不変性を照合する。
- 成功時だけメモリ上のExportReceiptを保持。確認画面では実際に照合した版のmetadataと使用量を表示する。確認後、保全側と書き出し側を再検査してから、その記録だけをTrashへ移動する。移動後も内容を検査する。
- 自動期限削除・完全削除・Trashを空にする機能は追加しない。Trash移動だけで空き容量が増えるとは表示しない。元と書き出し先を残す。失敗後は確認を無効化し、行を要確認/容量不明にする。
- 画面は親ウインドウのシート。検査/書き出し/整理中はアプリ内の通常操作と排他する。中断できない同期I/Oを「キャンセル済み」と偽らず、終了まで待つ案内を出す。
- 長いパスを含む確認対象は固定高さのスクロール領域に表示し、選択コピーできる。英語のCancelにAppKitがEscapeを自動設定する挙動を試験で検出し、全言語でReturnの既定をCancelへ明示した。TrashボタンにReturnを割り当てない。
- Finderが作った`.DS_Store`は論理使用量に含め、保全記録ではない補助情報として表示する。整理不可・補助情報だけでは起動時に案内しない。

通常の転送/Undoエンジンは変更していない。旧RecoveryJournal.entries/exportも維持し、manifest読取を共通化した。保全コピーは通常Undoの参照先ではなく、今回の整理は通常Undo履歴に入れない。

## 自動試験

新規はCore 14メソッド、AppKit 4メソッド。すべてUUID付きの`explorer-recovery-storage-*` / `explorer-recovery-ui-*`一時領域を使用。Trashは一時領域内への移動関数、Pasteboardと通知も専用に分離する。

| 対象 | 検証 |
| --- | --- |
| 一覧・容量 | 正常/破損記録の混在、全ファイルと未記録部分のサイズ、未作成領域と権限拒否の区別、Finder補助情報の分類 |
| 書き出し | 新規フォルダと全内容、未記録部分、リンク/壊れたリンクをリンクとしてコピー、参照先を数えず変更しない |
| 外部競合 | 同じサイズ・更新日時を戻した保全側/書き出し側の更新、転送中の更新、照合した版のmetadataとサイズ、出力や保全コピーの欠落 |
| 失敗 | ENOSPC注入、内容破損注入、Trash拒否、移動後の更新を検出。元・部分出力・Trash・照合済み出力を削除/上書きしない |
| 不正記録 | JSON破損、manifest欠落/リンク、記録フォルダのリンク、危険な保存名、空/未認識状態、領域内への書き出しを拒否 |
| UI・排他 | 照合前の整理無効、確認のキャンセル既定、日本語とliteralパス、失敗後に確認を流用しない、通常操作を排他、非常に長いパスでも確認詳細を保持 |

最終の[対象試験](recovery-tests.log)はCore 18件（既存RecoveryFailureTests 4件を含む）とAppKit 4件が成功した。

## 全体の回帰結果

| 検証 | 最終結果・証跡 |
| --- | --- |
| Core XCTest | 145件中132件成功、13件スキップ、失敗なし。[swift-tests.log](swift-tests.log) |
| App Swift Testing | 62件成功＋実シート用キー統合7件成功（合計69件、2環境で網羅）。[swift-tests.log](swift-tests.log)、[keyboard-integration-tests.log](keyboard-integration-tests.log) |
| 配布Python | 21件成功、模擬サーバー、実配信なし。[python-tests.log](python-tests.log) |
| Universalビルド | arm64/x86_64成功。[build-universal.log](build-universal.log) |
| 最終チェック | 署名、アーキテクチャ、シェル/リソース構文、差分、fixture内容照合。[final-checks.log](final-checks.log) |

この操作環境では既知のAppKit実行上の制約があるため、`zsh scripts/test.sh --skip KeyboardIntegrationTests`を通常の制限環境で実行し、`zsh scripts/test.sh --filter KeyboardIntegrationTests`を通常のmacOS実行権限で実行した。各最終サマリーを確認しており、途中終了を合格に数えていない。[Issue #15の実行環境記録](../../2026-11-28/issue-15/runner-notes.md)も参照。CI構成は維持し、今回のブランチはまだActionsで実行していない。なお、前段の[PR #22のCI](https://github.com/you-sk/MacExplorer/actions/runs/46159269283)ではmacos-15上で当時のSwift Testing 65件を一括実行して成功しており、このホスト固有の制約と区別する。

13件のスキップは従来の子プロセス用入口・容量不足・専用ボリューム・測定のオプトイン試験。通常のSIGKILL試験はCore全体に含む。今回の容量不足/Trash拒否は決定的な注入試験であり、新しい実ディスク満杯/実ボリューム切断試験ではない。新しい仮想ボリュームは作成していない。既知のx86_64非推奨やAppKit/sandbox診断は成功/失敗と区別する。

## 実画面とデータ保全

別bundle IDの`Issue16 Recovery.app`をDemoDataモードで起動し、[専用fixture](gui-fixture.json)を使用した。通常アプリの保全領域は使用しない。正常・壊れたJSON・保存項目欠落の3記録と、元の場所にある「外部更新後」の内容を用意し、保全コピーはそれと異なる旧内容にした。

1. 3記録・697バイトを表示。破損と欠落は要確認、書き出し/整理が無効で、日本語の原因とパスを表示。[初回一覧](gui-inventory.png)、[欠落AX](gui-missing-ax.txt)。
2. 正常記録だけをExports配下の新規フォルダへ書き出す。別ウインドウで`operation.json`、`source-0`、`unrecorded-partial`の3項目と照合済みの表示を確認。[書き出しAX](gui-export-ax.txt)。
3. 整理確認をキャンセルし、3記録が残ることを確認。その後改めて対象を確認してTrashへ移動。2記録・343バイトとなり、壊れた/欠落記録は残った。元と書き出し先を変更せず、成功時にTrashのパスを表示。[整理後画面](gui-organized.png)、[AX](gui-organized-ax.txt)。
4. シェルからのTrash読取はmacOSのプライバシー保護に拒否されたため、権限設定は変更しなかった。Finderで対象のUUIDフォルダだけを選び「戻す」で専用一時領域へ回収した。[回収先AX](gui-finder-returned-ax.txt)。回収後に全baselineファイルと書き出し先のSHA-256を照合し、一致した。[照合ログ](gui-data-verification.log)。他のTrash項目の移動・削除やTrashを空にする操作は行っていない。
5. Finderによる`.DS_Store`生成と「Close」の翻訳漏れを観測して修正。最終版では3記録＋補助情報1件・合計11 KBと表示し、正常記録を既定選択、補助情報を破損記録扱いしないこと、「閉じる」の日本語を確認。[最終一覧](gui-final-inventory.png)、[AX](gui-final-inventory-ax.txt)。
6. 最終版で再書き出しして別の新規フォルダを生成。スクロール可能な詳細と、青い既定のキャンセル・赤いTrashボタンが同時に見えることを確認。[最終確認画面](gui-final-confirm.png)、[AX](gui-final-confirm-ax.txt)。テキスト詳細にフォーカスがある最初のReturnはフォーカス移動、次のReturnでキャンセルとなり、記録が残った。[キャンセル後AX](gui-final-cancelled-ax.txt)。
7. 最終の元・保全コピー・2つの書き出し先をSHA-256で照合後、今回所有する一時領域と検証用.appのみ片付けた。実アプリの保全領域・ユーザーファイル・一般クリップボード・システムのセキュリティ設定は変更していない。

`gui-confirm.png`は改善前の全文型確認、`gui-final-confirm.png`が最終の固定高さ版。途中のAX取得で一時的なAXErrorが出た箇所は再観測して確認した。初回のReturnの反応を含むツール/フォーカスの観測を、1回のReturnで常に閉じる保証として記録しない。

## 残る保証範囲

表示は論理サイズであり解放可能な実容量ではない。全ACL/xattr/resource fork等の完全照合、親ディレクトリ交換等の全競合の原子性、電源断/物理故障/物理抜去は保証しない。検査上限は100,000ノード/128階層、別ボリュームへの直接マウントは拒否する。大規模領域の性能はIssue #17、Intel実機・最小対応OS・今回のVoiceOver実音声/専用カーソルは未検証。
