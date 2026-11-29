# 大量ファイル・大容量処理（Issue #17）

## 実装

`FileSystem.DirectoryReader`は、サブディレクトリへ降りないDirectoryEnumeratorから1項目ずつ読み取る。通常一覧は既存APIの配列を返すが、検索は全件配列を作らず100件/200msのバッチを通知し、結果上限で読み取りを止める。名前の消失/子のmetadata拒否は従来どおり名前を残し、列挙自体の失敗は空の成功にしない。隠し項目・package・リンクの表示/検索規則を維持する。

ツリーは`FileSystem.listFolders`を使う。通常ファイルにはFinderタグ等の詳細を読まず、フォルダの表示に必要なmetadataだけを取得する。リンク先のフォルダは従来どおり表示可能だが、検索はリンクを再帰しない。FolderSidebarのキャンセルをdetached workerへ伝播させ、再構築後も古い読み込みを続けない。

`FileOperations`と`RecoveryStorage`ではSHA-256の読み取りチャンクと再帰ノードのFoundation一時オブジェクトをautoreleasepoolで解放する。検査対象の情報やダイジェストは保持する。ファイル全体読み取り・構造/リンク/アクセス権・identity/ctime・転送後と復旧前後の検査を省略せず、キャッシュされたハッシュを安全判断に再利用しない。

通常転送の元/既存先を読む最初のsnapshotだけは、ノードと1 MiB読み取り単位でTaskのキャンセルを確認する。まだ変更を始めていないので、ここで安全に中止できる。変更開始後の照合・rollback・Undoの検査はキャンセルで省略しない。キャンセル済みTaskでcommit直後に停止しても、従来の復旧検査を通して両方の元データを残す回帰試験を追加した。

## 再測定

```sh
EXPLORER_PERFORMANCE_BENCHMARK=1 NSUnbufferedIO=YES zsh scripts/test.sh --filter LargeDirectoryTests
```

UUID付き`explorer-performance-*`一時領域だけを作成し、終了時に片付ける。固定上限は100フォルダ×20小ファイル＋直下2,000小ファイル（計4,100項目）、64 MiBファイル1個。転送/保全/書き出しによる複製を含めても論理payloadは約320 MiB未満（filesystem metadata/ブロック割当は別）。外部ディスク・ユーザーデータ・システムTrashは使わない。Trash操作は同じ一時領域への移動に置き換える。

列挙、ツリー、全検索、最初の100結果、一覧/ツリー/検索/転送のキャンセル待ち、照合付き64 MiB転送、4,000小ファイル転送、保全一覧・照合付き書き出しを測る。データはSHA-256または4,000ファイル全内容で照合する。各phaseの`ru_maxrss`はそのプロセスの累積peak RSS（macOSではbytes）であり、phase単独の使用量や解放後の現在値ではない。メインActorの5ms ticker回数/最大間隔も記録する。ベンチマーク自身のハッシュ読み取りもチャンクごとに解放する。

追加の広い領域は`EXPLORER_WIDE_DIRECTORY_BENCHMARK=1 zsh scripts/test.sh --filter LargeDirectoryTests.testWideDirectoryAndSearchLimitSample`で測れる。20,000個の1 byteファイルと256空フォルダを作り、一覧/ソート/ツリー/検索上限を確認する。別fixtureとして終了時に削除する。

通常CIでは性能試験は明示的skipにし、小規模の意味的回帰試験とAppKit応答性試験を実行する。速度やRSSを固定閾値で合否にせず、スケジューラやキャッシュによる揺れを記録する。AppKit試験は実コンポーネントとメインActorでの自動検証で、ウインドウを操作した目視・VoiceOver・ディスク故障試験の代わりではない。

## 限界

- 通常一覧/ソート/ツリーの完成済み表示は全表示項目を保持する。無制限の大きさを定メモリで扱う実装にはしていない。検索上限20,000件、保全1記録100,000ノード/128階層の安全上限は変更しない。
- FileManager.copyItem、OSのディレクトリ列挙/metadata読み取り、NASや切断先へのI/Oの最中は即時キャンセルを保証できない。転送/保全の開始後は安全な停止まで待つ。保全管理画面は引き続き中断不可と表示する。
- 今回の上限を超える100万項目やTB、実NAS/低速媒体、電源断/物理抜去、Intel実機の性能を実証したとはしない。
- 高速なAPFSローカルキャッシュありの参考値。rawコピーはcloneになり得るのでSHA検査込みの処理と同条件ではない。検査I/Oをなくす最適化は行わない。

[測定・回帰記録](validation/2026-11-29/issue-17/README.md)
