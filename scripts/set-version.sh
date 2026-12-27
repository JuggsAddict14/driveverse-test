#!/bin/bash
# Sets MARKETING_VERSION and increments CURRENT_PROJECT_VERSION in
# Config/Version.xcconfig. Run this on a release branch before opening the PR.
#
# Usage:
#   ./scripts/set-version.sh 1.3         -> 1.3.0  (feature milestone)
#   ./scripts/set-version.sh 1.3.0       -> 1.3.0
#   ./scripts/set-version.sh 1.2.1       -> 1.2.1  (hotfix group)
set -euo pipefail
cd "$(dirname "$0")/.."

raw="${1:-}"
if [[ ! "$raw" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    echo "Usage: $0 <version>   e.g. $0 1.3   or   $0 1.2.1" >&2
    exit 1
fi

if [[ "$raw" =~ ^[0-9]+\.[0-9]+$ ]]; then
    version="${raw}.0"
else
    version="$raw"
fi

file="Config/Version.xcconfig"
current_build="$(sed -n 's/^CURRENT_PROJECT_VERSION *= *\([0-9][0-9]*\).*/\1/p' "$file" | head -n 1)"
current_build="${current_build:-0}"
build=$((current_build + 1))

cat > "$file" <<EOF
// Single source of truth for the app + widget versions.
// Bump with scripts/set-version.sh (or edit by hand) before tagging a release.
//
// Versioning follows SemVer:
//   Feature milestone: 1.2.0 -> 1.3.0 (MINOR)
//   Hotfix group:      1.2.0 -> 1.2.1 -> 1.2.2 (PATCH)
// CURRENT_PROJECT_VERSION must increase on every release.
MARKETING_VERSION = $version
CURRENT_PROJECT_VERSION = $build
EOF

echo "Version set to $version (build $build)."
echo "Commit this change, open/merge the PR into main, then tag the release:"
echo "  git tag -a v$version -m \"DriveVerse $version\" && git push origin v$version"
