# Issue #4：検査直後の競合と転送内容の照合

2026-11-28 JST。PR #8をマージ（`4c57601adc6613266a451ae9be592af3da8175ac`）し、Issue #3のCLOSEDを確認した。その最新mainから `codex/transfer-integrity-races` を作成した。本ブランチのpush・PR作成・Issue #4のクローズは行っていない。

## 修正前の再現

[red-tests.log](red-tests.log) は修正前のコードに追加回帰テストを実行した記録。

- 転送出力だけを同サイズ・同mtimeで破損させると、元の内容との不一致を検出する前に宛先のTrash操作へ進んだ。
- Trash操作直前の外部更新が、成功として報告され、更新版がTrashに移って元パスから消えた。操作前の保全も成功時処理で削除された。
- Undoの削除側でも、検査後の更新が成功として取り込まれてしまった。

これらを新しい期待値で検査して失敗を確認した後、転送内容照合・操作後の再検査・上書きしない戻し処理を追加した。

## 実装と試験の範囲

詳細な比較項目、残る競合窓、通常ファイル・フォルダ・リンク・Undoの扱いは[TRANSFER-INTEGRITY.md](../../../TRANSFER-INTEGRITY.md)を参照。

`TransferIntegrityTests` は15メソッド（うち64 MiB測定1件）で、以下を専用UUID付き一時データにより確認する。

| ケース | 確認する結果 |
| --- | --- |
| 転送出力を同size/mtimeの別内容へ変更（コピー/模擬別ボリューム移動） | 宛先・元データをTrashへ送る前に拒否。元/旧宛先は不変。破損出力はパスを案内して保持 |
| フォルダの配下ファイルの破損・同じ長さの別リンク先・項目欠落 | 木全体の内容不一致として拒否し、元の木と旧宛先を保持 |
| 公開直前に宛先がファイル/リンクで占有される | RENAME_EXCLが上書きを拒否。リンク先の実データも不変 |
| 置換のTrash検査直後に宛先をファイル/リンクへ交換 | 操作後に検知。元の名前が空いていれば変更物を戻して停止。元データと旧宛先の保全が残る |
| 同ボリューム移動の検査直後に移動元をファイル/リンクへ交換 | 移動後の期待値不一致を検知し停止。更新版は宛先、元の版と旧宛先は別置き/保全/Trashに残る。成功・切り取り消費・Undo登録しない |
| 移動中にフォルダ配下のファイルを更新 | 更新された木を宛先に保持し、元の木と旧宛先の保全を書き出せる |
| 別ボリューム分岐の元Trash直前に外部更新 | 更新版を元へ返し停止。転送出力を保全し、旧宛先を復元 |
| Trash中に元パスが再作成される | 新しい占有物を上書きせず、変更版をテスト用Trashに維持。操作前保全も回収可能 |
| UndoのTrash直前の変更と、後続restore直前の変更 | 成功や新しい期待値に採用せず停止。変更版・元データ・保全を維持し、既存Undo履歴も残る |
| rollback中の旧宛先退避データが最後の検査直後に変わる | 変更版を失わず、成功扱いせず全保全先を案内。旧内容もJournalから回収可能 |
| コピー中の移動元更新 | 更新版と完成済みの旧内容stagingを両方残す |
| 公開前にstagingが外部変更される | 変更済みstagingを後片付けで削除せず、そのパスを表示 |
| 日本語名・%@・%を含むパスで内容不一致 | 実際の失敗レポートからNSAlertを作成し、英語/日本語の説明・保全先・未公開コピー・文字どおりのパスが維持される |

一部のケースはvolume IDを注入して別ボリュームの分岐を制御しており、それ自体を実切断や実別デバイスの試験とは呼ばない。内部 `beforeMutation` は最後のSnapshot検査後、実rename/Trashの前に実行される。本番の公開initializerではno-op。

## 検証結果

| 検証 | 結果 | 証跡 |
| --- | --- | --- |
| 通常テスト（64 MiB測定を有効化、最終のフォルダ競合・文言調整前） | XCTest 122件中118件成功・4件スキップ、Swift Testing 32件成功 | [swift-tests.log](swift-tests.log) |
| 最終コードの全テスト（専用ボリューム＋64 MiB測定） | XCTest 123件中121件成功・子エントリー2件スキップ、Swift Testing 32件成功 | [swift-volume-tests.log](swift-volume-tests.log) |
| 既存の実容量不足試験2件 | 実ENOSPCを確認し成功。今回のTrash再検査・staging後片付け変更後も元データ・旧宛先を維持 | 同上のTransferVolumeTests / RecoveryVolumeTests |
| Universalビルドと署名 | arm64/x86_64生成、アドホック署名検証成功 | [build-universal.log](build-universal.log)、[final-checks.log](final-checks.log) |
| Python配布テスト | 21件成功。FakeR2使用、実配信なし | [python-tests.log](python-tests.log) |
| 英日リソース構文・差分・一時領域 | 検査成功 | [final-checks.log](final-checks.log) |

通常CIでは測定をオプトインにしているため、子エントリー2件・ボリューム2件・測定1件の計5件をスキップする。既存の実SIGKILL 21シナリオは引き続き通常の全テストに含む。

既存のMidOperationCrashTestsで、子プロセスとの到達通知をファイルの存在だけで判断した際、内容がまだ読めず失敗することがあった。worker PIDの書き込みをatomicにし、PIDとJSONが正しく読めることまで期限付きで待つよう試験の同期を補強した。停止地点や保全条件を緩めたり、単に待ち時間を延長したりしてはいない。最終実行では21シナリオも成功。

64 MiBの最終参考測定は、生のFileManagerが約0.23 ms、保全・検査込みエンジンが約437 ms（[timing.json](timing.json)とログの `INTEGRITY_TIMING` 行）。キャッシュとAPFS cloneの影響を含み、保全・identity確認・内容検査込みの全体時間である。生コピーとの時間差が今回追加した照合だけのコストではない。

## 作業領域・後片付け・制約

- コア試験は `explorer-integrity-*`、表示試験は `explorer-integrity-ja-*` の専用一時データを使う。照合後にそのfixtureだけを削除する。Trashもfixture内に注入し、ユーザーの実ファイルやシステムTrashを使わない。
- 既存の容量不足試験用に新しい256 MiB APFSイメージを `/private/tmp/explorer-p0-volume.npRzKA` に作成した。capacity・device ID・専用mountpointのガードを通ったイメージのみを埋めた。検証後に通常アンマウントし、イメージは残した（[volume-detach.log](volume-detach.log)）。
- 既知のx86_64非推奨警告、hdiutilの非推奨警告、既存検索テストのsandbox_extension_issue_file診断は失敗とは区別する。
- 日本語表示は実際のレポートから生成するNSAlertとリソースを自動検証した。今回、新規エラーシートの実画面目視は行っていない。
- 本変更は非協調writerとの競合を完全排除するものではない。検査後の継続書き込み、後片付け検査とunlinkの窓、親ディレクトリ交換、全メタデータ、電源断等の限界は仕様文書に明記した。Issue #5の実切断/使用不可/OS Trash拒否は残る。
