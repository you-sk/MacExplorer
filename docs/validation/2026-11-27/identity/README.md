# Independent publication preparation

The application identifier is io.github.you-sk.MacExplorer. The update menu opens the you-sk/MacExplorer GitHub Releases page. The application has no Sparkle feed URL or public key and automatic installation stays disabled.

- swift-tests.log records 95 XCTest successes, one dedicated-volume test skipped, and 28 Swift Testing successes. New checks cover the source app identity, manual release URL, disabled updater, and preference migration identity.
- python-tests.log records 21 successful tests, including the retired R2 transport and independent plist configuration. Published Explorer messages come from FakeR2 tests.
- package.log records a Universal build, ad-hoc signature validation, and local ZIP/checksum creation.
- artifacts.json records the package identity, architectures, ZIP integrity and SHA-256.
- publication-review.log records the tracked-file credential-pattern review. Historical upstream service examples remain in docs/upstream-release-config for reference.

The remote GitHub Actions workflow and browser release-page opening have not been executed in this validation. Dedicated update signatures, notarization and automatic upgrade verification remain tasks for production binary distribution. Configuration migration is covered by model tests. The new identity may need separate macOS privacy and login approvals.
