# 強制終了後の回収：検証結果

2026-11-27、ローカルApple Silicon Macで実施。検証対象は本ディレクトリを追加した変更。GitHubへのpushや外部サービスへの配信は実施していない。

| 検証 | 結果 | ログ |
| --- | --- | --- |
| `zsh scripts/test.sh` | XCTest 101件中99件成功、2件スキップ、失敗0。Swift Testing 28件成功 | [swift-tests.log](swift-tests.log) |
| 強制終了→別プロセスで回収 | 上記に含む15ケース全成功。SIGKILLを実際に送信、操作前の内容と置換前宛先を照合、外部更新不変 | 同上 `CrashRecoveryTests` |
| ネストしたフォルダ・シンボリックリンク・長い名前 | 保全を有効にしたコピー成功、元と同じ内容・リンク先、成功時のjournal削除 | 同上 |
| journal作成失敗・破損記録・再帰的書き出し | 元データ不変、保全データを削除せずエラー | 同上 |
| `python3 -m unittest discover -s Tests/ReleaseTests -v` | 21件成功 | [python-tests.log](python-tests.log) |
| `zsh scripts/build.sh --universal` | 成功、`build/MacExplorer.app` 生成 | [build-universal.log](build-universal.log) |
| `lipo -archs build/MacExplorer.app/Contents/MacOS/Explorer` | `x86_64 arm64` | 本記録 |
| `codesign --verify --deep --strict build/MacExplorer.app` | 終了コード0 | 本記録 |
| `git diff --check` | 終了コード0 | 本記録 |

スキップ2件は子プロセス専用エントリー（親から15回の強制終了・15回の回収として起動）とオプトインの実ボリューム試験。今回の別ボリューム分岐はvolume ID注入での再現。実際のボリューム切断や電源断の試験ではない。

Pythonの初回実行はsandboxによりループバックHTTPサーバーのbindが拒否された。権限を拡張して再実行し21件成功。テストのFakeR2出力 `Published Explorer ...` はメモリ内の偽ストレージへの処理であり、実際の公開ではない。

Swiftの実行時には既存の検索試験で `sandbox_extension_issue_file` の診断が出るが、全対象アサーションは成功。コンパイル警告・エラーは最終実行ログにない。復旧ダイアログの実画面は未確認。

詳細な仕様と制約は[CRASH-RECOVERY.md](../../../CRASH-RECOVERY.md)を参照。
