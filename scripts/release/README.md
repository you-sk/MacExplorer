# Legacy publisher regression fixtures

The R2 manifest and publisher functions are retained for regression tests against FakeR2. The transport is retired and always fails before invoking a network client. The reserved macexplorer.invalid host is fixture data. Active development packaging uses scripts/release.sh and the manual GitHub Actions artifact workflow. See docs/RELEASING.md for the current release procedure.
