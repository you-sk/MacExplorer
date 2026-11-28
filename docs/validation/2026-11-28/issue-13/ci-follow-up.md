# PR #20のCI追補

初回Actions [46149523850](https://github.com/you-sk/MacExplorer/actions/runs/46149523850)（head `5e2b835`）は既存のContextActionsTests.fileMenusの最後、未選択時のProperties確認で失敗した。Cmd+LのPathInputTestsは成功した。

folderDestinationは読み込み中にnilになり、メニューは未選択時のフォルダPropertiesを出さない。DirectoryWatcherは監視開始後に初期スキャンとの差分照合のためchanged()を呼び、非同期の再読み込みを開始し得る。既存試験は最初のload/sortだけを待ち、その後の監視開始通知とは同期していなかった。

変更はメニュー試験のfixtureのみ。view生成直後、最初のawait前に当該browserのwatcherを解放し、保留refreshをキャンセルする。静的なメニュー内容の試験から外部変更入力を分離し、load/sortの完了後にloading=false、error=nil、folderDestination!=nilを明示検査する。Propertiesの期待値は削除・緩和していない。sleepの追加、リトライ、試験の無効化、CIの並列数削減は行わない。アプリの監視/メニュー/入力処理は変更しない。

ローカルではContextActionsTests 3件と全Swiftテストを再実行し成功した。ログはcontext-menu-tests.log、swift-tests.logを参照。配布処理/アプリ実行ファイルはこの追補で変更していない。
