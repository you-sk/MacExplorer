# Issue #19：配布準備と対応環境の検証

2026-11-29 JST。PR #25の成功head `0e94696`を確認してマージ（`10efd35b286a0ec185715e033482a90dd32b6a3a`）。Issue #18のCLOSEDを確認し、同commitから`codex/distribution-readiness`を作成した。

[PR #25](pr-25-merged.json)、[Issue #18](issue-18-closed.json)、[Issue #19要件](issue-19.json)、[環境](environment.json)。Issue #19は**配布準備の対応可能部分まで**で、実署名・公証・実機等の未完了項目を残す。push・PR作成・Issue #19のクローズは行わない。

## 今回の変更

- `inspect_app.py`：bundle identity/版/宣言最低OS、必要なSparkleコード・英日リソース・ライセンス、全Mach-OのUniversal/minimum OS、署名と検査中の内容不変性を確認。配布モードだけ実Developer ID/team/runtime/timestamp/get-task-allow/ticket/Gatekeeperも要求する。
- `prepare_development.py`/`release.sh`：新規stagingでコピー/ZIP生成、安全なパス検査、展開後の署名/全内容manifestを照合する。元appを再確認し、開発用ラベル・checksum・reportを生成する。既存出力ディレクトリを予約で保護し、過去の成果物を上書きしない。
- CIに同じ読み取り専用app検査、OS/arch/Xcode記録、20分上限を追加。手動梱包は既存30分、成果物保持は1日のまま。追加uploadは小さいverification.jsonだけ。公開/署名/公証ワークフローを有効化しない。
- [配布準備手順](../../../RELEASING.md)、[対象環境と未確認事項](../../../DISTRIBUTION-VALIDATION.md)を整備した。既存ファイル操作/回収/日本語化のアプリコードは変更していない。

## 静的検査と実ZIP

[検査report](development-artifact.json)でmainのarm64/x86_64双方がminimum OS 14.0、同梱コードも14.0以下であることを確認した。SDK/load command値は実OSでの動作証明に使わない。コード署名はad-hocで、notarizationはnot-checked、runtimeCompatibilityはnot-tested-by-this-toolと明示する。

初回の検査器はvtool出力のlinker `version 1267.0`をminimum OSと誤認して拒否した（[初回エラー](initial-artifact-errors.log)）。LC_BUILD_VERSION/LC_VERSION_MIN_MACOSXごとに読むよう修正し、同じ出力形式の回帰を追加した。Sparkleの実Autoupdateのminosは12.0で、SDK版やlinker版を要件とはみなさない。

[実梱包log](development-packaging.log)、[生成物の場所/SHA-256/サイズ](prepared-artifact.json)。新規の`build/issue19-development-*/0.11.3/`にレビュー用のdevelopment-only ZIP（約3.56 MB）とchecksum/reportを残した。一般配布承認を示す成果物ではない。公開はしていない。

実ZIPをdittoで作成・展開し、全ファイル内容/相対リンク/POSIX権限のmanifestと署名を再検査する。これは全ACL/xattrの完全一致や任意の第三者ZIPを安全にインストールする機能ではない。ZIPの検査予算は100,000エントリ/展開サイズ1 GiB。stagingは今回所有する領域だけを片付ける。

[旧出力の保護](existing-artifact-protection.json)では実在する`build/releases/0.11.3`に対するCLIが非0で拒否し、既存ZIP/checksumのSHA-256が変わらないことを確認した。専用一時データのENOSPC注入でも元appを変更せず、最終ディレクトリや成功reportを作らない。終了0の成功は全段階を通った後だけ表示する。

## 署名・公証の境界

通常macOS権限でも[署名identityは0件](signing-availability.json)。証明書名/秘密鍵を記録せず件数だけ保存した。実appの[配布用検査は拒否](distribution-rejection.log)され、成功JSONは出ない。Developer IDの架空team `ABCDEF1234`は拒否試験用で、実teamではない。

Developer ID/team/runtime/timestamp/ticket/Gatekeeperの成功分岐・失敗分岐は**模擬tool出力**で検証した。実署名・公証受理として数えない。現在のcodesignで`-d --xml --entitlements -`のXML出力も確認し、旧`:-`の非推奨構文を使わない。

notarytoolへの送信、ticket付与、証明書/キーチェーン/アカウント/GitHub secret変更、公開リリース、自動更新の鍵生成/有効化は行っていない。[独立リポジトリのRelease一覧](github-releases.json)は今回空で、実アップグレード用の公開旧版は確認できない。

## Rosetta補助確認

`arch -x86_64 /usr/bin/true`が成功したため、追加インストールせずx86_64テストを試した。最初の[SwiftPM経由](rosetta-core-tests.log)は、ネイティブarm64 helperがx86_64 bundleをロードしようとして失敗した。テスト実行成功とはみなさない。

同じx86_64専用bundleを、Universal xctest runnerのx86_64 sliceで直接実行した。

```sh
zsh scripts/test.sh --arch x86_64 --filter ExplorerCoreTests.FileOperationTests
# 上はこのホストでのhelperのarch不一致で停止。生成したbundleを以下で実行
arch -x86_64 /Applications/Xcode.app/Contents/Developer/usr/bin/xctest \
  -XCTest ExplorerCoreTests.FileOperationTests .build/out/Products/Debug/ExplorerCoreTests.xctest
```

[28件成功](rosetta-direct-tests.log)、[実行前のbundleはx86_64だけ](rosetta-bundle-architecture.log)。コピー/移動/置換/Undo/エラー/外部競合/リンク等は各既存試験の専用一時領域で実行し、Trashもその領域内への置換関数を使う。ネイティブ回帰前にarm64へ再ビルドし、[bundleのarch](native-bundle-architecture.log)も記録した。Apple Silicon上のRosettaでありIntel実機/UI/最低OS確認の代わりではない。

## 全体回帰

| 対象 | 結果・証跡 |
| --- | --- |
| Core XCTest | 154件中139成功、15skip、失敗なし。[swift-tests.log](swift-tests.log) |
| App Swift Testing | 68件＋実シート用キー統合7件成功、計75件。[swift-tests.log](swift-tests.log)、[keyboard-integration-tests.log](keyboard-integration-tests.log) |
| Python全体 | 36件成功、実ZIP往復も明示的に有効化。[python-tests.log](python-tests.log) |
| 新規artifact単体 | 15件中14成功、実ZIP往復1件を通常はskip。[artifact-unit-tests.log](artifact-unit-tests.log)。上の全体runではその1件も実行済み |
| 変更初期の実梱包対象run | 当時の新規13件成功。[artifact-integration-tests.log](artifact-integration-tests.log)。最終は必須runtime/resource欠落とflat resource bundleの回帰を追加し15件 |
| Universal | arm64/x86_64成功。[build-universal.log](build-universal.log) |
| Actions YAML | Ruby/Psychで構文をparse。[workflow-syntax.log](workflow-syntax.log)。リモートActions実行の代わりではない |

App実シートはホスト既知の制約により通常macOS権限で分離し、その他Swiftは制限環境で実行。App全件を単一commandで通したとはしない。Coreの15skipは既存のvolume/容量/子プロセス入口/性能opt-in。通常SIGKILL回帰は含む。専用volumeの物理/SMB/File Provider試験を今回新しく実施したとはしない。

Pythonの模擬サーバー/旧FakeR2の「Published Explorer…」はテスト出力で、実ネットワークへの配信ではない。新規unitはUUID付き`macexplorer-artifact-*`一時領域だけを使う。既存appの元ファイルやユーザーの実ファイルを操作しない。

## 残件と所有者の準備

1. 配布対象を確定し、Intel実機、macOS 14、専用NAS/File Provider環境で[検証表](../../../DISTRIBUTION-VALIDATION.md)を埋める。
2. 有効なDeveloper ID証明書/秘密鍵とTeam ID、公証用profileを所有者側で準備する。秘密情報をソースやチャットへ渡す必要はない。準備後の署名/送信/外部設定は別途実施範囲を確認する。
3. 署名済み候補のGatekeeper初回起動/TCC許可/回収/実アップグレードを検証し、一般配布の承認を別途行う。
4. 自動更新は独立鍵/署名feed/改ざん拒否/再起動延期/失敗後起動を別段階で検証する。今回の準備を理由に有効化しない。

この未完了範囲のため、Issue #19全体の完了や一般配布可能とは報告しない。質問した環境/認証の準備状況は未回答で、未提供の実機やアカウントにアクセスしたとはみなさない。

[最終検査](final-checks.log)は署名・architecture・plist/シェル構文・Python AST・差分、旧出力と新ZIPのSHA-256を確認。[片付け](cleanup.log)で一時fixtureなしを確認し、レビュー用開発ZIPだけをローカルへ残した。新規workflowはローカルで構文確認済みだが、このブランチのActionsは未実行。
