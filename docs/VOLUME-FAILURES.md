# ボリューム切断・使用不可・Trash拒否

Issue #5。実施記録・実OSエラー・ハッシュは[検証記録](validation/2026-11-28/issue-5/README.md)を参照。

## 実行時の保護

FileOperationEngineは操作開始時に、各元項目のボリュームと宛先ディレクトリの実device IDを記録する。取得できる場合はボリュームUUIDも記録する。以後の進捗通知待ちの後、転送前後、公開前後、rollback、Undoの前に再確認する。UUIDの取得にはキャッシュを除いたURLを使う。テストで転送方式を制御するvolumeID注入とは別に、実ファイルシステムの識別を行う。

通常のアンマウント後、同じパスのディレクトリがホスト側に残る場合がある。開始時のボリュームと異なる場所には、後続転送・復旧・一時出力の後片付けを進めない。元データや旧宛先を自動的に戻せない場合は、保全先と中断理由を返す。失敗を成功・切り取り消費として数えない。先行して成功した項目は部分成功として報告し、その分だけ切り取り状態から取り除く。

Snapshotにも取得可能なボリュームUUIDを含め、Undoは残る全ステップの元/復元先ボリュームを先に確認する。再接続でdevice IDが変わった場合は、同じUUIDでもUndoを保守的に拒否する。IDを緩めて自動復旧せず、残ったTrash/Journalから別の新規フォルダへ書き出す。保全先自体が切断されている間は、その保全データは読めない。

OSのTrash呼び出しが拒否された場合は、アプリの説明と元パス・保全先を構造化して返す。OSの診断文はそのまま添える。EROFS/NSFileWriteVolumeReadOnlyErrorは、一般の権限拒否と分けて英日表示する。

## 保証しない範囲

- 操作を呼び出す前に既に切断され、URLがホスト側の普通のフォルダを指している場合、URLだけでは過去にどのボリュームを意図したか分からない。UIのマウント世代管理は今回追加していない。
- 識別検査と実I/Oは原子的ではない。最後の検査直後の切断、親ディレクトリ交換、同じ識別値が再利用される再マウントを完全に排除するものではない。ディレクトリFDによる隔離やOSのマウントロックではない。
- 再帰コピーの配下に含まれる別マウントを個別追跡する仕組みではない。
- 今回の切断は専用ディスクイメージに対する通常アンマウント。開いたI/O中の物理抜去、force detach、電源断、ストレージ故障は未検証であり、保証対象に広げない。
- 読み取り専用イメージでの実Trash拒否は確認したが、TCC拒否、ネットワーク切断、各社ファイルシステム固有のTrash実装は未確認。

内容照合と外部更新の競合に関する共通制約は[TRANSFER-INTEGRITY.md](TRANSFER-INTEGRITY.md)も参照。

## 再実行

通常CIはボリュームを操作しない。`VolumeAvailabilityTests`の8件は環境変数がなければスキップする。表示テストの実レポート照合も同変数がある場合に実行する。

新しい専用イメージを用意する例（256 MiB上限、管理者権限不要）。既存のマウント先や物理ディスクを指定しない。

```zsh
volume_root=$(mktemp -d /private/tmp/explorer-p0-volume.XXXXXX)
uuidgen > "$volume_root/owner.txt"
mkdir "$volume_root/mount"
hdiutil create -size 256m -fs APFS -volname MacExplorerVolumeFailure "$volume_root/test.dmg"
hdiutil attach -nobrowse -mountpoint "$volume_root/mount" "$volume_root/test.dmg"
cp "$volume_root/owner.txt" "$volume_root/mount/.macexplorer-test-owner"
EXPLORER_VOLUME_FAILURE_ROOT="$volume_root" \
EXPLORER_P0_TEST_MOUNT="$volume_root/mount" \
EXPLORER_INTEGRITY_BENCHMARK=1 zsh scripts/test.sh
```

テストは親パス・UUID所有トークン・異なるdevice ID・容量上限を検査し、そのマウント先だけを通常切断/再接続する。再接続前にはホスト側マウント先が空であることを確認し、残ったデータへ覆いかぶせてマウントしない。Trash拒否を調べる元データだけは実OS APIへ渡すが、その他の退避はfixture内のテストTrashを使う。システムTrashを空にしない。

実レポートは`$volume_root/ui-reports.json`へ記録し、同じ全テスト実行の後続Appテストで英日NSAlert・失敗ステータス・切り取り残件を検証する。表示テスト単体では、新しいCoreテスト実行後のレポートを使うこと。物理ディスクや普段使いのボリュームで実行しない。

終了後は所有トークンを再確認して当該マウント先だけを通常アンマウントする。失敗したらforceを使わず状況を調べる。イメージは確認用に残せる。
