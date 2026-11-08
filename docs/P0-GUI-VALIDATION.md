# P0修正版の実機確認

2026-11-08 JST。対象: ソースコミット01199eeの修正を含む、前回生成のUniversal build/Explorer.app。旧プロセスを終了して当該.appを再起動。Apple Siliconで確認。アプリコードの追加変更はなし。

## 環境と方法

専用fixture `/private/tmp/explorer-p0-gui-e5j5yaf4` にSource/report.txt（source-v1改行）とDestination/report.txt（destination-old改行）を作成。UI操作はCUA、データ内容の確認/外部writer相当の変更はPython。ユーザーの実ファイルは使わない。OS Trashを使うReplace/Undoはこのfixtureのファイルのみ対象。Trash全体の削除・空にする操作は行っていない。

## 実際の観測

|操作|UI観測と内容の確認|結果|
|---|---|---|
|Cmd+C → 別フォルダでCmd+V|同名競合シートでFrom/To、4選択肢とReplaceのTrash退避説明を確認|成功|
|Replaceコピー|Copy complete、Undo Copy有効。元/宛先内容がsource-v1|成功|
|コピーUndo|Undo complete、宛先サイズが旧16bytesへ復帰|UI成功。後続の移動Undoで旧宛先内容も照合|
|Cmd+X → 別フォルダでCmd+V → Replace|Move complete、Undo Move有効、Paste無効。元が消え、宛先内容source-v1|成功|
|移動Undo|Undo complete。元内容source-v1、宛先内容destination-oldの両方を照合|成功|
|Keep Bothコピー|report - Copy.txtが追加、元のreport.txtは保持|成功|
|外部更新後のUndo|PythonでCopyをexternal update retainedへ更新。Undo couldn’t finishシートに変更パスとleft it untouchedを表示|成功：元/旧宛先/外部更新をすべて照合、保全確認|

最終内容とSHA-256をvalidation/p0-gui-files.jsonに保存。fixtureは証拠として残している（通常の一時領域なのでOSによる将来の掃除はあり得る）。検証で作った旧コピー等がOS Trashに残る場合もあり、他のTrash項目には手を触れていない。

## 追加の発見と確認範囲

Undo失敗のエラーシートを閉じた後も、下部ステータスが **Undo complete** と表示された。FileOperationController.finishはreport.errorがある場合にもcompleteを設定するため、エラーシートとは別に誤解を招く表示が残る。データ保全は成功したが、状態表示は未修正。次のP0の失敗表示項目に含める。

今回確認したのは公開済み出力が外部更新された後のUndo拒否と通常の転送・復元。commitとrollbackの極短時間の競合はGUIで再現したとは扱わず、前回の内部フック回帰テストの証拠に区別する。容量不足、実別volume、切断、電源断は未実施。
