# GitHub公開に向けた準備

2026-11-27にGitHub認証済みのyou-skアカウントを確認した。ローカルはaudit/explorer-baselineブランチで、元のGit履歴とLICENSEを保持している。upstreamはbinaryquest/MacExplorer、originはyou-sk/MacExplorer。公開先は通常リポジトリとして作成されており、確認時は既定ブランチ未設定。

## 確定した設定

- GitHubアカウントはyou-sk。認証はmacOSキーチェーン経由で確認済み。
- 公開先はhttps://github.com/you-sk/MacExplorer.git。GitHubのfork機能を使わず、独立した通常リポジトリとして公開する。
- 表示名と生成するアプリはMacExplorer / build/MacExplorer.app。
- 元履歴とライセンスを保持し、READMEに参考・派生元を記載する。
- bundle IDは現在io.bquick.explorer。公開配布前に自分の識別子へ移行し、既存設定の移行も確認する。

## 公開作業時に行うこと

- originの登録は完了。元の履歴を保持して通常リポジトリへ公開する。
- `git remote -v` で送信先を確認し、公開するブランチとREADME・ライセンス・ログを最終確認する。
- LICENSEとSupport/Licensesを保持する。公開ログに不要なローカルパスや認証情報が含まれていないか確認する。今回の検証ログには開発環境の絶対パスが含まれる。
- .github/workflows/release.ymlは上流の配布用設定を参照する。タグを作る前に、自分の配布方針に合わせて無効化または修正する。
- 公式の更新feed、Sparkle公開鍵、署名チーム、R2配布先は自分の配布用設定に分離する。現在のソースビルドではアップデートを無効にしている。
- ソース公開後、配布用.appを提供する段階でDeveloper ID署名・公証・更新署名を検討する。

公開先の作成・push・PR、認証情報や外部設定の変更は次の公開作業で実施する。
