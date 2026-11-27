# GitHub公開に向けた準備

2026-11-27にGitHub認証済みのyou-skアカウントを確認した。ローカルはaudit/explorer-baselineブランチで、元のGit履歴とLICENSEを保持している。upstreamはbinaryquest/MacExplorer、originはyou-sk/MacExplorer。公開先は通常リポジトリとして作成されており、確認時は既定ブランチ未設定。

## 確定した設定

- GitHubアカウントはyou-sk。認証はmacOSキーチェーン経由で確認済み。
- 公開先はhttps://github.com/you-sk/MacExplorer.git。GitHubのfork機能を使わず、独立した通常リポジトリとして公開する。
- 表示名と生成するアプリはMacExplorer / build/MacExplorer.app。
- 元履歴とライセンスを保持し、READMEに参考・派生元を記載する。
- bundle IDはio.github.you-sk.MacExplorer。以前の設定はexplorer.*項目だけを一度引き継ぐ。

## 公開作業時に行うこと

- originの登録は完了。元の履歴を保持して通常リポジトリへ公開する。
- `git remote -v` で送信先を確認し、公開するブランチとREADME・ライセンス・ログを最終確認する。
- LICENSEとSupport/Licensesを保持する。公開ログに不要なローカルパスや認証情報が含まれていないか確認する。今回の検証ログには開発環境の絶対パスが含まれる。
- リリースworkflowは手動の開発用アーカイブ作成に変更済み。公開前にActions artifactとチェックサムを確認する。
- 上流の更新feedと公開鍵を削除した。更新確認はyou-sk/MacExplorerのGitHub Releasesを開く。自動インストール用の鍵とfeedは、配布の準備が整った段階で設定する。
- ソース公開後、配布用.appを提供する段階でDeveloper ID署名・公証・更新署名を検討する。

公開先の作成・push・PR、認証情報や外部設定の変更は次の公開作業で実施する。

## 2026-11-27の公開前準備

現在のソースとworkflowは独立したリポジトリ向けに整理済み。READMEから上流の配布版への誘導と、その署名・公証を自分のビルドの実績として読める記述を置き換えた。上流のライセンスと著作権表示は維持している。

ソース公開のための認証と公開先は準備済み。公開するブランチを確認し、明示的なpush指示を受けてから送信する。開発用アーカイブの作成はローカルで検証する。外部配布する本番版では専用のDeveloper ID署名・公証と、必要に応じてSparkle署名鍵の設定が残る。
