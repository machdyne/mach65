#!/bin/sh
# mach65 -- publish build/release as the GitHub release of a tag (docs/releases.md).
#
#   tools/gh-release.sh 2026.12.06.1            publish
#   tools/gh-release.sh 2026.12.06.1 --draft    a draft, to look at first
#
# Needs the GitHub CLI (gh), logged in (gh auth login), and the release
# built for that tag (tools/release.sh 2026.12.06.1).
# Sources: none.
set -eu
cd "$(dirname "$0")/.."
TAG=${1:?"which tag? tools/gh-release.sh TAG [--draft]"}
DRAFT=${2:-}
OUT=build/release

command -v gh >/dev/null 2>&1 || { echo "gh-release: the GitHub CLI (gh) is missing"; exit 1; }
[ -f "$OUT/MANIFEST.json" ] || { echo "gh-release: no release in $OUT: run tools/release.sh $TAG"; exit 1; }
v=$(python3 -c "import json; print(json.load(open('$OUT/MANIFEST.json'))['version'])")
[ "$v" = "$TAG" ] || { echo "gh-release: $OUT is $v, not $TAG: run tools/release.sh $TAG"; exit 1; }
(cd "$OUT" && sha256sum -c --quiet SHA256SUMS) || { echo "gh-release: SHA256SUMS does not match"; exit 1; }

# the tag must exist on GitHub
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || { echo "gh-release: no tag $TAG here: git tag -a $TAG -m $TAG"; exit 1; }
git push origin "refs/tags/$TAG"

# gh runs here, in the repository (it finds the GitHub repository from it); the files by path
files=$(cd "$OUT" && ls mach65-*.bit mach65-card.zip mach65-*.nes mach65-*.a26 MANIFEST.json SHA256SUMS | sed "s|^|$OUT/|")
gh release create "$TAG" $DRAFT --verify-tag --prerelease --title "mach65 $TAG (experimental)" \
    --notes-file "$OUT/NOTES.md" $files
