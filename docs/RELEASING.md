# MacExplorer release preparation / 配布準備

Repository: https://github.com/you-sk/MacExplorer · Bundle: `io.github.you-sk.MacExplorer`.

The default packaging command produces a **development-only, ad-hoc signed artifact**, not a notarized public release. Automatic updates remain disabled. See the [compatibility and distribution validation matrix](DISTRIBUTION-VALIDATION.md) for tested environments and outstanding acceptance tests.

## 開発用成果物

```sh
zsh scripts/release.sh
# 既存.appを再ビルドせず検査して梱包する場合
zsh scripts/release.sh --app build/MacExplorer.app --output-root build/review-development
```

`<output-root>/<version>/`へ以下を生成する。

- `MacExplorer-<version>-development-macos-universal.zip`
- `checksums.txt`
- `verification.json`（`artifactKind: development-only`、`publicDistributionApproved: false`）

既存の同じバージョンの出力ディレクトリには書き込まない。再作成には別の`--output-root`を指定する。従来の`build/releases/0.11.3`等を自動削除・上書きしない。

梱包前にappを検査し、専用stagingへコピー、新規ZIPを作成、危険なZIPパス/外向きリンク/リンク下への書き込み/重複を拒否してから展開する。展開したappのコード署名と全内容manifestを照合し、元appの不変性も確認する。失敗時に成功reportを公開しない。元appや既存成果物は変更しない。作業用stagingだけを片付ける。ファイル内容・相対リンク・POSIX権限とコード署名を確認するが、全ACL/xattrの一致や任意の第三者ZIPの安全なインストール機構ではない。

手動Actionsの成果物はZIP・checksum・reportだけで、保存期間は引き続き1日。push/tagでは公開リリースを作らない。CIはテスト/Universal生成後に同じapp検査を行い、OS/arch/Xcodeも記録する。CIは20分、手動梱包は30分の上限。署名・公証用secretや新しい配布サービス設定は追加していない。

## 読み取り専用の検査

```sh
python3 scripts/release/inspect_app.py build/MacExplorer.app
# 将来、所有者が署名・公証を完了した候補に対して実施
python3 scripts/release/inspect_app.py build/release/MacExplorer.app \
  --mode distribution --team-id '<所有者の10文字Team ID>'
```

検査項目はbundle identity/版/最低OS/ライセンス同梱、自動更新無効、全Mach-Oのarm64/x86_64と最低OS、`codesign --verify --deep --strict`、検査中の内容不変性。最低OSの値は互換性の実行保証には使わない。

配布モードでは各コードのDeveloper ID Application、期待Team ID、hardened runtime、timestamp、get-task-allow無効も確認し、`stapler validate`と`spctl --assess`の成功が必要。ad-hoc・別team・未公証・Gatekeeper拒否は成功にしない。このモードは検査だけで、署名/送信/インストールやGatekeeperの設定変更はしない。認証なしの開発モードを配布モードの代わりに扱わない。検査成功でも実機・権限・アップグレードの承認は別途必要。

## 所有者が準備するもの

今回のMacでは通常権限でも有効なcodesigning identityは0件だった。Apple Developer Programの契約/証明書発行やアカウント設定変更は今回実施していない。

1. 配布対象OS/CPUと、Intel・macOS 14・専用NAS/File Providerの検証環境を決める。
2. 独立したDeveloper ID Application証明書と秘密鍵を所有者のキーチェーンへ準備し、Team IDを確認する。署名スクリプトは`MACEXPLORER_TEAM_ID`を検査する。
3. MacExplorer専用のnotarytoolキーチェーンprofileを所有者が準備する。秘密情報はチャット/ソースへ渡さず、Appleの認証手順に従う。
4. 独立版の公開version/buildと、実アップグレード試験の旧版を確定する。今回のGitHub Releases一覧は空で、公開は行っていない。

直接配布向けのDeveloper ID署名と公証の要件は[Appleの公証手順](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)を参照する。

## 署名・公証の実施手順（準備のみ、今回未実行）

所有者の準備と実施承認が揃った後に、以下の順序で行う。開発用ZIPをそのまま一般配布版にしない。

1. `DEVELOPER_ID_APPLICATION`と`MACEXPLORER_TEAM_ID`を指定して`zsh scripts/build.sh --release --universal`を実行する。出力は`build/release/MacExplorer.app`。`scripts/sign-app.sh`はnested codeを内側から署名し、実Teamを照合する。署名だけで自動更新は有効にならない。
2. 署名済みappを所有する新規作業領域へコピーしてZIP化し、`xcrun notarytool submit <submission.zip> --keychain-profile MacExplorer-notary --wait --output-format json`で送信する。提出IDと結果を保存し、終了0だけでなくJSONの`status == Accepted`を確認する。不承認/タイムアウトを成功にしない。必要時は同じ提出IDの`notarytool log`を保存する。
3. 受理後、`python3 scripts/release/stapler.py staple <候補.app>`、続いて`validate`を実行する。この既存helperは一時的なApple ticketサービス障害だけを上限付きで再試行し、未公証/拒否を見逃さない。
4. 同じappに`inspect_app.py --mode distribution --team-id ...`を実行する。ticketを付けた**後**に新規配布ZIPとSHA-256を作り直す。展開したappにも同じ検査を行い、実機/初回起動/権限/アップグレード試験を完了してから公開を別途承認する。

ticketを添付した後の再ZIP化と、開発機以外での確認は[Appleのカスタム公証フロー](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)と[配布パッケージ手順](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)に従う。今回notarytool送信、ticket付与、Developer ID署名、キーチェーン/証明書/GitHub secretの変更は行っていない。

## Preferences and independent identity

The app copies `explorer.*` preferences once from `io.bquick.explorer`, with `dev.local.explorer` as fallback. Existing preferences in the new domain win. Sparkle settings, credentials, login registrations and privacy permissions are not copied. Existing source domains remain available. These migration cases are covered by automated fixtures; actual signed upgrade/TCC behavior still needs the matrix checks.

## Automatic updates

Source builds have no Sparkle feed/public key and keep `ExplorerUpdatesEnabled` false. View Releases opens the independent GitHub page. The retired R2 publisher remains disabled; `scripts/ci-keychain.sh` is not wired into either current workflow and was not run.

Later use a MacExplorer-specific EdDSA key and independently signed HTTPS feed/archive, check identity and upgrade behavior end-to-end, then explicitly enable updates in a separate change. Keep private keys private and separate from Apple code signing. See [Sparkle's signing and update documentation](https://sparkle-project.org/documentation/). This issue does not enable a feed or generate keys.

Keep LICENSE and Support/Licenses in redistributed sources/apps; the artifact inspector checks inclusion. The README preserves attribution to upstream.
