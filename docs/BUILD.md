# 環境・ビルド・ローカルフォーク準備

調査日: 2026-11-08 JST。作業ルート: `/Users/yusukewatanabe/Documents/ai_dev/codex/mac-explorer-like-app`。

## Phase 0 の結果

|項目|確認結果|
|---|---|
|OS / CPU|macOS 27.0.1 (26A434)、arm64 / Apple Silicon|
|Xcode / CLT|Xcode 27.2 (27B52)、xcode-select=/Applications/Xcode.app/Contents/Developer、macOS SDK 27.2|
|Swift|6.4.2、arm64-apple-macosx27.0|
|Git / gh|Git 2.54.0 (Apple Git-157)、gh 2.103.3|
|GitHub認証|gh auth status: you-skのtoken無効。変更していない。公開cloneは認証不要で成功|
|Node / npm|15.3.0 / 7.0.14。BのNode18+要件には不足。採用Aは不要のため更新しない|
|Python|3.14.9、既存releaseテストに使用|
|初期ディレクトリ|空。既存ファイル、Git、AGENTS.mdなし|

必要ツールは採用Aのビルドに足りており、システム全体への導入や管理者操作は不要。sandbox内の最初のGit/Sparkle取得はDNS/アクセス制約で失敗したため、承認されたsandbox外コマンドで取得・実行。SIP/Gatekeeper、Finder、関連付け、ログイン項目は変更していない。

## 再現手順

```sh
cd /Users/yusukewatanabe/Documents/ai_dev/codex/mac-explorer-like-app
zsh scripts/build.sh
zsh scripts/test.sh
python3 -m unittest discover -s Tests/ReleaseTests -v
open build/Explorer.app --args --folder /private/tmp/mac-explorer-ui-audit -explorer.shortcut.enabled NO
```

フォルダ引数は存在する専用fixtureへ置換する。起動キー無効指定はこのプロセスの引数であり、永続設定の変更ではない。アプリは通常起動でセッション等の自身のUserDefaultsを保存し得る。

初回にSPMがPackage.resolvedのSparkle 2.10.0とバイナリartifactをダウンロードする。npm installは不要。scripts/build.shはrelease最適化ビルド、アイコン生成、Sparkle埋込、MIT/第三者ライセンス複写、**ad-hoc署名**、厳密署名検証を行う。開発時も.appを使えばFrameworkのrpathが正しく揃う。配布署名は不要。

両CPU向け:

```sh
zsh scripts/build.sh --universal
lipo -archs build/Explorer.app/Contents/MacOS/Explorer
codesign --verify --deep --strict build/Explorer.app
```

`--release` はDeveloper ID署名用なので今回使用しない。`scripts/release.sh`やpublish.pyの本番実行も行わない。

## 今回の実行結果

|検証|結果|
|---|---|
|初回ARMビルド|成功、ソース修正なし、build/Explorer.app生成|
|Universalビルド|成功、lipoでx86_64 arm64を確認|
|署名|codesign --verify --deep --strict成功、ad-hoc（公証なし）|
|最低OSのバイナリ設定|vtool -show-buildで両sliceのminos 14.0を確認。macOS14実機動作は未試験|
|起動|ARMビルドの.appを起動し専用fixtureのウィンドウ・一覧をCUAで確認。最終UniversalパッケージもARMで再起動し一覧とEnter移動を確認。Intel実機は未確認|
|Swiftテスト|XCTest 90件成功＋Swift Testing 24件成功、計114件。失敗0|
|Python releaseテスト|20件成功。最初はlocalhost bindのsandbox拒否で1件error、sandbox外で同じsuiteを再実行して成功|
|機能修正|なし。文書追加のみ|

Pythonログの「Published Explorer…」はFakeR2を使った既存unit testの出力であり、公開や実サービスへの配信ではない。

### 警告・制限

- ARMビルド・Swiftテストのログにcompiler warning/errorは検出しなかった。
- Universalビルドで「x86_64 architecture is deprecated for your deployment target (macOS 27.2)」警告。SDK27.2環境のIntel非推奨通知で、生成は成功し、実バイナリminosは14.0だった。Intel実機での互換性を断定しない。将来のCIはサポート対象SDK/Intel環境を固定する。
- バージョン取得のsandbox実行でDVTFilePathFSEventsとDARWIN_USER_CACHE_DIR警告。外側の実ビルドは成功したため、アプリ修正は行っていない。
- codesignの「replacing existing signature」は同梱Sparkleのローカル再署名で想定内。
- テストは実外部volume、電源断、macOS実Trash、全GUI操作を網羅しない。実機観測はFEATURE-AUDIT参照。

実行ログを `docs/validation/` に保存（ビルド・テストのみ、認証情報なし）。build/と.build/は既存.gitignoreで除外される。

## Gitの状態と将来の公開手順

元履歴7コミットを保持し、HEADは `cf1c4ec2859d19a4fc1f8faf5aa2361e000f0304`。作業ブランチ `audit/explorer-baseline`。remoteはupstream=https://github.com/binaryquest/MacExplorer.git、originは未設定。LICENSE/著作権・既存docsを保持し、新規監査文書のみ追加。新規ローカルcommitもまだ作成していない。

今回はGitHubリポジトリ作成、fork、push、PRを**一切実行していない**。

将来公開する際に、所有者が以下を実施する:

1. `gh auth login -h github.com` で再認証する（本人によるログイン）。
2. 公開先・名称・可視性を決定し、GitHubでbinaryquest/MacExplorerのforkを作成する。これは今回の作業範囲外。
3. `git remote add origin https://github.com/<owner>/<fork>.git`、`git remote -v`で送信先を確認する。
4. `git status`、差分、docs/validationログに秘密/個人データがないこと、LICENSEとSupport/Licensesの保持を確認し、監査成果をcommitする。元履歴をsquashして消さない。
5. 配布するならアプリ名称/bundle ID、元の更新feed・署名チーム・リリースworkflow/クラウド設定を自分のものへ分離する。今回は変更していない。元のSparkle更新先へフォークを混ぜない。
6. 公開する内容を確認してから `git push -u origin audit/explorer-baseline`。PRの要否は別途決定する。

今後の同期は `git fetch upstream` 後に差分確認、merge/rebase方針を選ぶ。上記の外部変更は本ドキュメントの手順提示だけでは実行許可とみなさない。

## P0修正後の検証（2026-11-08）

FileOperations.transferの外部更新保全と内部障害注入点、FileOperationTestsの4メソッドを追加。Swiftテストは94+24=118件成功。Universal.appも再生成した。初回の「ソース修正なし」「新規監査文書のみ」は初回調査時点の記録であり、現在はこのP0変更を含む。詳細はP0-RECOVERY-VALIDATION.md、ログはvalidation/p0-*.logを参照。

## ローカル履歴の区切りと後続準備

- `7fdc72c`: 初回調査文書と基準ビルド/テストログのみ。
- `01199ee`: P0外部更新保全のソース修正、4回帰テスト、更新文書と修正前後ログ。
- 後続の実機確認と次P0の確定範囲はP0-GUI-VALIDATION.md / P0-NEXT-SCOPE.mdへ記録。

上記はローカルcommit。初回記録の「未コミット」は調査当時の状態であり、現在は履歴を区切って保存済み。GitHubリポジトリ作成・push・PRは実行していない。

## 独立した公開先向けの構成（2026-11-27）

最新のアプリはbuild/MacExplorer.app、bundle IDはio.github.you-sk.MacExplorer。旧io.bquick.explorerのexplorer.*設定を一度だけ取り込み、新しい設定を優先する。権限とログイン項目は新しい識別子に対してmacOS側で扱われる。

zsh scripts/release.shで、build/releases/<version>へUniversal開発用ZIPとchecksums.txtを作成する。更新確認はyou-sk/MacExplorerのGitHub Releasesをブラウザで開く。自動インストールの設定と本番配布署名はdocs/RELEASING.mdを参照。過去の開発記録にある上流向け配信手順は、現行の手順で置き換えている。

## ボリューム異常系の追加試験（Issue #5）

通常CIでは切断試験を行わない。所有トークン付き256 MiB APFSイメージを明示して実行する手順と安全ガードは[VOLUME-FAILURES.md](VOLUME-FAILURES.md)を参照。切断・読み取り専用化・実OS Trash拒否を扱うので、普段使いのボリュームを指定しない。`scripts/test.sh`は`--filter`等を`swift test`へ渡せるが、最終検証では全テストを実行する。

### Issue #15のローカルAppKit試験

macOS 27.0.1の今回の操作環境では、実シートが必要なKeyboardIntegrationTestsと、既存のwindow.sendEventを使う入力試験を異なる実行権限で確認した。`zsh scripts/test.sh --skip KeyboardIntegrationTests`と、通常のmacOS実行環境での`zsh scripts/test.sh --filter KeyboardIntegrationTests`の両方で全件を網羅する。終了コード0だけでなく最終のテスト件数・サマリーも確認する。[実際の制約と記録](validation/2026-11-28/issue-15/runner-notes.md)を参照。CIの既定の全テスト実行は維持している。

## Issue #19：開発用成果物の検査と梱包

`python3 scripts/release/inspect_app.py build/MacExplorer.app`で静的検査を実行できる。`zsh scripts/release.sh --app build/MacExplorer.app --output-root build/review-development`は既存出力を上書きせず、新規のdevelopment-only ZIP/checksum/verification.jsonを作り、展開後の内容と署名を再検査する。既存アーカイブ名に`-development-`が追加された。過去の初回調査での「release.sh未実行」は当時の記録で、現行の開発用梱包は禁止していない。Developer ID署名・公証送信は別段階で、今回未実行。[配布準備と所有者の準備事項](RELEASING.md)、[対応環境の検証表](DISTRIBUTION-VALIDATION.md)。
