# GitHub公開に向けた準備

2026-11-27時点で公開リポジトリの作成前。ローカルはaudit/explorer-baselineブランチで、元のGit履歴とLICENSEを保持している。upstreamはbinaryquest/MacExplorer、originは未設定。

## ご本人にお願いすること

1. ターミナルで `gh auth login -h github.com` を実行して認証する。今回の `gh auth status` はyou-skのトークン無効と報告した。完了後に同じstatusコマンドで確認する。
2. 公開する個人アカウントまたはOrganizationと、リポジトリ名を決める。公開forkとして元プロジェクトとの関係を残す形を想定している。
3. アプリの名称とbundle IDを決める。ソース公開時のREADMEには変更内容と開発段階を記載し、現在のアプリを公式配布版と見分けられるようにする。

## 公開作業時に行うこと

- GitHubでbinaryquest/MacExplorerのforkを作成し、自分のforkをoriginに登録する。例えば `git remote add origin https://github.com/<owner>/<repo>.git` を使う。
- `git remote -v` で送信先を確認し、公開するブランチとREADME・ライセンス・ログを最終確認する。
- LICENSEとSupport/Licensesを保持する。公開ログに不要なローカルパスや認証情報が含まれていないか確認する。今回の検証ログには開発環境の絶対パスが含まれる。
- .github/workflows/release.ymlは上流の配布用設定を参照する。タグを作る前に、自分の配布方針に合わせて無効化または修正する。
- 公式の更新feed、Sparkle公開鍵、署名チーム、R2配布先は自分の配布用設定に分離する。現在のソースビルドではアップデートを無効にしている。
- ソース公開後、配布用.appを提供する段階でDeveloper ID署名・公証・更新署名を検討する。

公開先の作成・push・PR、認証情報や外部設定の変更は次の公開作業で実施する。
