# AppKit試験の実行環境

このmacOS 27.0.1の制限された実行環境では、新規統合試験のNSWindow.beginSheetがシートを接続できなかった。通常のmacOS実行権限で同じ試験を行うと接続でき、保護条件を確認できた。

一方、権限を広げて全テストを実行すると、既存PathInputTestsのwindow.sendEventを含む経路で終了コード0のまま最終Swift Testingサマリーが出なかった。非並列の全体実行でも、PathInputTests単独の新しいプロセスでも起きたため、新規キーテストとの同時フォーカス競合だけが原因とは判断していない。成功とは数えない。

最終ローカル検証は実行環境を分ける。

1. 通常の制限環境で `zsh scripts/test.sh --skip KeyboardIntegrationTests`。既存の全Core/AppテストとFileKeyboardTestsを実行する。
2. 通常のmacOS実行権限で `zsh scripts/test.sh --filter KeyboardIntegrationTests`。専用一時データ、専用Pasteboard、模擬Trash、永続化しないWorkspaceを使用する。

プロセスの終了コードに加え、それぞれの最終テスト件数・完了サマリーも確認する。テストを削除・無条件スキップしたり、シート保護条件を緩めたりはしない。CIは通常のmacOS runnerで既定の全テストを実行する構成を維持する。今回のブランチは未pushのため、CI上の確認はまだ行っていない。
