#!/bin/zsh
set -euo pipefail
PROJECT_ROOT="${0:A:h:h}"
cd "$PROJECT_ROOT"
# Prepare a local, ad-hoc signed development artifact for review.
zsh scripts/build.sh --universal
VERSION=$(plutil -extract CFBundleShortVersionString raw Support/Info.plist)
OUTPUT="$PROJECT_ROOT/build/releases/$VERSION"
mkdir -p "$OUTPUT"
ARCHIVE="$OUTPUT/MacExplorer-$VERSION-macos-universal.zip"
ditto -c -k --keepParent build/MacExplorer.app "$ARCHIVE"
(cd "$OUTPUT" && shasum -a 256 "${ARCHIVE:t}" > checksums.txt)
printf 'Prepared local development archive: %s\n' "$ARCHIVE"
