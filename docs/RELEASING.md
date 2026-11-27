# MacExplorer release preparation

The public repository is https://github.com/you-sk/MacExplorer. The application identifier is io.github.you-sk.MacExplorer. The release menu opens https://github.com/you-sk/MacExplorer/releases.

## Current packaging

Run zsh scripts/release.sh on macOS. It builds an ad-hoc signed universal MacExplorer.app, creates build/releases/<version>/MacExplorer-<version>-macos-universal.zip, and writes checksums.txt. Review the archive and checksums before attaching them to a GitHub Release.

The Prepare MacExplorer development artifact workflow is triggered manually. Uploaded ZIPs and checksums expire after one day (retention-days: 1). Only ZIPs and checksums are uploaded. It tests and stores an Actions artifact with read-only repository permissions. Source pushes and tags do not publish a release. The former R2 transport is retired. Historical configuration examples live in upstream-release-config.

## Identity and preferences

The app copies explorer.* preferences once from io.bquick.explorer, with dev.local.explorer as a fallback. Existing preferences in the new domain take precedence. Sparkle preferences, credentials, login registrations, and privacy permissions are not copied. macOS may request permissions separately for the new identity. The source domains remain available.

## Automatic updates

Source builds contain no Sparkle feed URL or public key and keep ExplorerUpdatesEnabled false. View Releases opens the GitHub page in the browser. This supports checking available releases while independent signed update distribution is prepared.

To enable automatic installation later, create a MacExplorer-specific Sparkle signing key, store the private key securely, and add the public key plus an independently hosted HTTPS appcast URL to the application configuration. Sign the feed and every update archive, verify the downloaded artifact and matching bundle identity, then enable the updater after an end-to-end upgrade test. A GitHub release asset named appcast.xml can host the feed, provided the feed and archive signatures are verified. The updater settings are disabled until a valid feed and key are configured.

## Signed distribution

Developer ID distribution requires the owner's Apple Developer credentials and notarization setup. scripts/sign-app.sh accepts a Developer ID identity with MACEXPLORER_TEAM_ID and verifies the resulting team. A signed build alone keeps automatic installation disabled. Configure the signing and notarization process before distributing a production build. Ad-hoc development artifacts have no Apple notarization.

Keep LICENSE and Support/Licenses in every redistributed source archive and application. The README identifies the upstream project and the changes in this repository.
