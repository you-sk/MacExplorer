# 2026-11-27 再検証

未コミットだった安全性修正、日本語化第一弾、最後のウインドウを閉じた際の終了設定を対象に再検証した。

- baseline-tests.log に通常のSwiftテストを記録。95件成功、専用ボリューム試験1件スキップ、Swift Testing 25件成功。
- baseline-volume-tests.log に新規256 MiB APFSイメージ上での再実行を記録。XCTest 96件とSwift Testing 25件が成功。
- release-tests.log にPythonの公開処理テスト20件の成功を記録。テスト内の偽ストレージを使用。
- baseline-build.log にUniversalビルドとad-hoc署名検証を記録。
- SDKのIntel非推奨警告、およびsandboxのAppKit診断は各ログに含まれる。

検査直後の非協調writerとの競合と、強制終了後の永続的な復旧は残作業。内容ハッシュ検証は大きいファイルで読み取り負荷が増えるため、今後の性能評価対象。
