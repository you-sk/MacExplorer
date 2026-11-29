# Issue #17：大量ファイルと大容量転送の応答性

2026-11-29 JST。PR #23を`6808c20abfd2dd91799bb16c1eccb2956f6f7033`としてマージし、Issue #16のCLOSEDを確認後、同commitから`codex/large-directory-performance`を作成した。Issue #17の変更はローカルのみ。push・PR作成・Issue #17のクローズは今回行わない。

[仕様・再測定手順・限界](../../../PERFORMANCE.md)。Apple Silicon / macOS 27.0.1、Xcode.appのSwift、debug XCTestプロセス。上限付き一時fixtureは4,100項目と64 MiBファイル。各試験のUUID領域は自動削除し、system Trashは一度も呼ばない。

## 比較方法

初回は[baseline.log](baseline.log)と[after.log](after.log)でボトルネックを調べた。ここでは試験自身のdigest関数にautoreleasepoolがなかった。その後、測定器も修正し、小ファイル転送・保全領域と各phaseのheartbeat/キャンセル待ちを追加した。[after-expanded.log](after-expanded.log)はその中間観測で、最終版とは分ける。

最終比較は、merge済みソースを`git archive 6808c20 Sources Tests Package.swift scripts`で無追跡の`.build/issue17-baseline`へ展開し、同一の最終ベンチマークを追加して実施する。旧ソースのツリー取得だけ`FileSystem.list(...).filter(\.isNavigable)`へ置き換える。基準ソースそのものは変更しない。20,256項目の追加測定は変更後だけで、変更前との比較には混ぜない。既存の同版Sparkle cache/artifactをコピーして使い、作業中のソースや履歴は置換しない。依存の再取得がnetworkに到達できなかった試行は測定に含めない。

最初の拡張試行には、ローカルの既知のSwiftPM helperの問題でbuild成功後にテストsummaryなしで終了するものがあった。これを成功として数えず、再実行した。最初のAppKit試行[targeted.log](targeted.log)では/tmp aliasのURL完全一致で対象nodeを見つけられず失敗し、既存テストと同じSidebarNodeIDの正規化で照合するよう試験を修正した。[targeted-final.log](targeted-final.log)で列挙・検索・実ツリーと一覧の応答性を確認した。

## 安全性と確認範囲

- 64 MiB転送の前後と保全書き出しのSHA-256一致、4,000小ファイルの転送先全内容一致。
- 列挙のshallow性、hidden/package/directory symlink/broken symlink、フォルダのFinder色、読み取り拒否を空成功にしないこと、途中キャンセル。
- キャンセル済みTaskでcommit後に失敗した場合も、rollbackが検査を省略せずコピー元・既存先・保全コピーを保持する。
- 実AppKitコンポーネントで1,240項目の表示と40フォルダの展開中にメインActorが動くこと、展開で右一覧を移動しないこと、新しいナビゲーションを古い読み取りが上書きしないこと。
- 全て自動試験。今回、大規模データのGUI目視・VoiceOver実音声・実媒体の故障試験は追加しない。性能以外の既存P0回帰も全体試験で確認する。

最終測定器の初回は、書き出し先のUUIDサブフォルダを省いた検証パスが間違っていたため最後のassertionで失敗した（[ログ](baseline-fixture-path-failure.log)）。測定器を修正し、[baseline-final.log](baseline-final.log)で内容照合まで成功した。最終比較はこの成功runだけを使用する。

## 最終測定

変更前1回、変更後3回。キャッシュあり・同一ホストの参考値で、独立した性能保証や統計的有意差とはしない。時間は秒、RSSはdecimal MB。

| 測定 | 変更前 | 変更後3回の範囲 |
| --- | ---: | ---: |
| 一覧2,100項目 | 0.302 | 0.311–0.319 |
| ツリー100フォルダ | 0.182 | 0.144–0.147 |
| 全検索4,100項目 | 0.394 | 0.424–0.437 |
| 最初の100結果 | 0.179 | 0.0115–0.0122 |
| 一覧キャンセル待ち | 0.115 | 0.000068–0.000114 |
| ツリーキャンセル待ち | 0.114 | 0.00179–0.00251 |
| 検索キャンセル待ち | 0.116 | 0.000198–0.000566 |
| 照合/保全付き64 MiB転送 | 0.518 | 0.388–0.393 |
| 同phase終了時process peak RSS | 787.5 MB | 45.1–45.3 MB |
| 変更前検査の転送キャンセル待ち | 0.0754 | 0.000158–0.000412 |
| 4,000小ファイル照合/保全付き転送 | 19.314 | 18.931–19.227 |
| 同phase終了時process peak RSS | 872.2 MB | 53.3–53.5 MB |
| 保全一覧1記録 | 0.00101 | 0.000839–0.000911 |
| 64 MiB照合付き保全書き出し | 0.157 | 0.136–0.137 |

[変更後1](after-final-1.log)、[変更後2](after-final-2.log)、[変更後3](after-final-3.log)、[抽出値](metrics.json)。一覧/検索の総時間はわずかに増えており、全処理が高速化したとは報告しない。メモリ寿命と初動/キャンセル待ちの改善が主目的。小ファイルの転送は引き続き19秒程度の検査I/Oが必要になる。記録作成から書き出しまで元データを保持し、全照合と新しいキャンセル済みTaskのrollback回帰を3回とも通過した。

[20,256項目の追加測定](wide-directory.log)は一覧2.087秒、ソート0.185秒、ツリー1.402秒、検索2.082秒で上限20,000件を検出。process peak RSSは88.0 MB、測定phase内のheartbeat最大間隔は16.7ms。大量項目を全て保持する一覧のメモリ増加は残る。これはNAS/低速ディスクでの保証ではない。

## 回帰検証

- [Core/App](swift-tests.log)：Core 150件中135件成功、15件skip、失敗なし。App Swift Testing 63件成功。
- [キー実ウインドウ統合](keyboard-integration-tests.log)：7件成功。App合計70件を2環境で確認。ホストの既知のAppKit制約に従い、キー実シートのみ通常macOS実行権限で分離。単一commandで全件成功とはしない。
- [性能の明示試験](wide-directory.log)：通常skipの2性能試験は別途opt-inで実行し成功。残る13skipは従来のvolume/容量/測定/子プロセス用入口。SIGKILLの通常シナリオは全体回帰に含む。
- [Python](python-tests.log)：21件成功、ローカル模擬サーバーのみ。最初の制限環境ではloopback listenが拒否されたため[環境エラー](python-sandbox.log)を保存し、通常実行権限で再実行した。配信・公開なし。

比較用ソース4ファイルがmerge commitとbyte単位で一致することを確認し[hash記録](baseline-source.json)を保存した。測定用ソースコピー/依存キャッシュと試験fixtureは最終確認後に片付け、通常アプリやユーザーの保全領域は操作しない。

- [Universalビルド](build-universal.log)：arm64/x86_64とも成功。macOS 27.2 SDKの既知のx86_64非推奨警告あり。今回のコード由来のコンパイル警告は見つからなかった。
- [最終チェック](final-checks.log)：両architecture、deep/strictコード署名、シェル構文、英日stringsのplutil、git diff --checkが成功。
- [片付け](cleanup.log)：ログに出た全UUID fixtureの消失を確認し、専用の比較用ソース/キャッシュも削除した。実機の通常アプリは起動/終了/置換操作をしていない（ビルド出力.appの再生成のみ）。

通常の開発用.appは`build/MacExplorer.app`へ生成済み。今回の性能改善は専用ブランチのローカル変更であり、Actionsは未実行。PR #23のマージによりIssue #16は閉じているが、Issue #17は開いたままにする。次の公開段階でこのブランチをpushし、同じ回帰をmacos-15 Actionsで確認する。
