# PR #12マージ後の残課題整理

2026-11-28 JST。PR #12はMERGED（`3bf8ca49ed8ef1b7104fab1b1f106a6259d9ffc7`）、Issue #6はCLOSED。未完了Issue・PRの一覧はいずれも空だった。確認時点のJSONを同ディレクトリに保存した。

最新mainから`codex/remaining-work-priorities`を作成し、`docs/IMPLEMENTATION-PLAN.md`の現況を更新した。実装済みP0/日本語化と、観測された不具合候補、未実装の操作性改善、未検証の保証範囲を分けた。初回監査とP0範囲文書は履歴として残し、最新計画へ案内した。

確認した主な資料・ソース:

- Issue #1〜#6およびPR #7〜#12の既存検証記録
- FolderSidebar.rebuild/sync：ノード再作成、選択同期、非同期読込
- PathBar.beginEditing/update/controlTextDidEndEditing、ExplorerWindow.makeFirstResponder、Workspace.activatePane：アドレス入力の切り分け候補。原因確定や今回の再現試験はしていない
- FileTableView/FileCollectionView：Backspaceの戻る割り当て
- SessionStore/Workspace：既存セッション保存と残るツリー/ペイン/列の保存課題
- TRANSFER-INTEGRITY.md、VOLUME-FAILURES.md：競合/メタデータ/故障の保証限界
- RELEASING.md：開発用署名、一般配布用の署名/公証と更新設定の区別

アプリのソース・テスト・設定は変更していない。新しい機能実装、破壊的試験、Issue/PR作成、公開はしていない。文書差分とJSON構文を検査した。テスト/ビルドはPR #12の成功済みActionsを参照し、この文書更新のためには再実行していない。
