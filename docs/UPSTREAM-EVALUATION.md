# フォーク元評価

調査日: 2026-11-08 (JST)。READMEの宣伝、ソース確認、今回の実行結果を区別する。未採用2候補のビルド・実機試験は未実施。

## 結論

**候補A binaryquest/MacExplorer を採用する。** 公式サイトの「Explore the source」リンクから公開GitHubへ到達し、実ファイルのMIT LICENSEを確認した。独立アプリとしてツリー＋単一一覧を使える。追加のデュアルペインは任意であり、目標レイアウトの代替ではない。

優先順位1の操作性はA/B/Cすべて実装がある。Aはフォルダツリーが標準構成で、ファイル操作の競合解決・復旧・Undo・専用テストがBより充実し、Cより小さなCore/App分離構成とUniversalビルド手順を持つため選定。安全性が保証済みという判断ではない。とくに展開状態の永続化は不足する。

## 一次資料

- [A 公式製品ページ](https://www.binaryquest.com/apps/explorer)
- [A ソース・README](https://github.com/binaryquest/MacExplorer)、[LICENSE](https://github.com/binaryquest/MacExplorer/blob/main/LICENSE)、[Issues](https://github.com/binaryquest/MacExplorer/issues)
- [B ソース・README](https://github.com/Malaiac/sublime-explorer)、[LICENSE](https://github.com/Malaiac/sublime-explorer/blob/main/LICENSE)、[Issues](https://github.com/Malaiac/sublime-explorer/issues)
- [C ソース・README](https://github.com/zerolfx/Tursora)、[LICENSE](https://github.com/zerolfx/Tursora/blob/main/LICENSE)、[Issues](https://github.com/zerolfx/Tursora/issues)

以下は取得コミットのソースと公開GitHub APIに基づく独自比較。公開ページの表示と取得ソースが変わる場合はコミットを基準にする。

|評価項目|A MacExplorer|B Sublime Explorer|C Tursora|
|---|---|---|---|
|公開ソース・正式リポジトリ|公式サイトからbinaryquest/MacExplorerにリンクあり|指定されたMalaiac/sublime-explorer公開|指定されたzerolfx/Tursora公開、製品サイトと相互参照|
|ライセンス|MIT、2026 MacExplorer contributors|MIT、2026 malaiac|MIT、2026 zerol|
|改造・再配布|MIT本文・著作権表示を保持。第三者条件も保持|同左|同左|
|言語・UI|Swift 6、AppKit、SPM、Sparkle|JavaScript、HTML/CSS、Electron 41、marked 17|Swift/AppKit、SPM、SwiftTerm、Sparkle|
|ツリー＋一覧|FolderSidebar / BrowserViewController、通常単一一覧＋共通ツリー|renderer.jsのDOMツリー＋一覧|任意のFoldersPanelController＋一覧。独立2一覧も可能|
|展開と選択|willExpand→読込、selectionDidChange→移動、syncingで再入抑止|開閉ボタンstopPropagation、行クリックで移動|didExpand→読込/expanded集合、selectionDidChange→onOpen|
|Windows風操作|Enter、F2、Option矢印、Ctrl/Cmdのコピー等。Delete差異あり|README上は主要キーが揃う|Mac流を基本に変更可能なショートカット、目標との差分整理が必要|
|安全性|actor直列化、RENAME_EXCL、staging、競合4択、Trash退避、Undo検証|fs.cpが上書き抑止なし。rename失敗全般をcopy+rmへフォールバック。renameも競合確認なし。最優先条件に不利|Model/FileOperationsに集中、豊富なSmokeTest。ただし今回その全経路の安全性・実動作は未検証|
|Intel / ARM|公式配布Universal、scripts/build.sh --universal。今回の実績はBUILD参照|README配布はARM、ElectronのIntelビルド可否は未試験|配布はARM、Intelビルド・実機動作未確認|
|ビルド|macOS14+、Swift6、zsh scripts/build.sh、test.sh|Node18+、npm install/start/build。現環境Node15は要更新（A採用には不要）|macOS14+、README推奨Swift6.2+/SDK26、cd app; tools/make-app.sh|
|最新コミット日時|2026-10-14T23:09:39+06:00|2026-03-25T12:57:37+01:00|2026-09-26T13:23:59+08:00|
|履歴・継続状況|7コミット、非archive、開発初期|8コミット、非archive、半年超更新なし|64コミット、非archive、詳細な研究記録と多数のsmoke検証|
|Issue|API確認でopen 0（PR込み0）|同左|同左|
|保守性|CoreとApp分離、XCTest。ただしBrowserViewController/Files操作は大きい|少数の大きなmain/renderer、テストscriptなし|Model/UI分離・詳細docs、統合smokeが巨大で学習コスト高め|
|日本語化|英語文字列直書き、リソース導入が必要|DOM/JS直書き、翻訳辞書とUI分離が必要|英語UI、同様に翻訳基盤追加が必要|
|軽さ|native、公式配布約3.6MB（今回は性能計測なし）|Electronランタイムが必要、メモリ実測なし|nativeだが端末等機能範囲が広い、性能実測なし|

## 取得した基準コミット

- A: `cf1c4ec2859d19a4fc1f8faf5aa2361e000f0304`
- B: `f73eacdffeeb20afc110a7d97a8b93b455cb92b5`
- C: `1f4a484f4a007c26dc73878f61368aaaa5bc9f4d`

B/Cは比較用に /private/tmp/mac-explorer-candidate-b と -c へ取得。Aの履歴全体を作業ルートに保持。Issueが0でも欠陥がないことや将来の保守継続は保証しない。

## 第三者ライセンス

採用AのPackage.swift依存はSparkle 2.10.0のみ（Package.resolved固定）。Support/Licenses/Sparkle.txtを確認: Sparkle本体のMIT形式表示、bsdiffのBSD条件、saisのMIT形式、その他同梱コンポーネントの表示を含む。ビルドスクリプトはLICENSEとこのディレクトリを.appのResourcesへコピーする。今後更新時は実際の同梱バイナリと表示の一致を再確認する。BのElectron/markedおよびCのSwiftTerm/Sparkleの全推移依存ライセンス棚卸しは未実施（未採用）。
