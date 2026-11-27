# 2026-11-27 再検証

未コミットだった安全性修正、日本語化第一弾、最後のウインドウを閉じた際の終了設定を対象に再検証した。

- baseline-tests.log に通常のSwiftテストを記録。95件成功、専用ボリューム試験1件スキップ、Swift Testing 25件成功。
- baseline-volume-tests.log に新規256 MiB APFSイメージ上での再実行を記録。XCTest 96件とSwift Testing 25件が成功。
- release-tests.log にPythonの公開処理テスト20件の成功を記録。テスト内の偽ストレージを使用。
- baseline-build.log にUniversalビルドとad-hoc署名検証を記録。
- SDKのIntel非推奨警告、およびsandboxのAppKit診断は各ログに含まれる。

検査直後の非協調writerとの競合と、強制終了後の永続的な復旧は残作業。内容ハッシュ検証は大きいファイルで読み取り負荷が増えるため、今後の性能評価対象。

## 日本語化第二弾

- localization-tests.log にXCTest 95件成功・専用ボリューム試験1件スキップと、Swift Testing 27件成功を記録。
- LocalizationTestsで日本語リソースと書式引数を確認。列の並べ替えキーとコンテキストメニューのアクションが維持されることを検証。
- localization-build.log とlocalization-package.log にUniversalビルド、署名、バイナリのSHA-256、パッケージ内の日本語リソースの確認を記録。
- localization-resources.log に代表的な列見出しと操作ラベルの翻訳を保存。
- 実機確認ツールは2026-11-27の2回の接続でtimeoutReachedを返した。今回の日本語化追加分の実画面確認は未実施。

日本語化の追加範囲は列見出し、ツールバー、並べ替え・検索オプション、右クリックメニュー。ファイル操作の詳細エラー・復旧案内、ファイル種類、件数等は後続の翻訳対象。
