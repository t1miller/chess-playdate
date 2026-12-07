#!/bin/bash
# Prepares a release: sets the next version in src/pdxinfo (and raises its
# buildNumber by one, so the Playdate installs it over the last one), and
# adds its entry, listing the pull requests merged since the last release,
# to the top of CHANGELOG.md. The "Cut release" GitHub Action runs this and
# opens the release pull request; merging it publishes the release (see
# "Releases" in README.md). One version for GitHub, the Catalog and itch.io.
#
#   tools/cut_release.sh <patch|minor|major>
#
# The bump starts from the newest vX.Y.Z tag, or, before the first tag, from
# the version in src/pdxinfo (1.0 is read as 1.0.0, so minor makes 1.1.0).
# Prints the new version.
set -euo pipefail
cd "$(dirname "$0")/.."

BUMP=${1:-}
case "$BUMP" in patch|minor|major) ;; *)
    echo "usage: tools/cut_release.sh <patch|minor|major>" >&2; exit 1 ;;
esac

LAST_TAG=$(git tag --list 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -n 1)
# the version to bump: the last release's, or before the first tag the
# version in src/pdxinfo (the one on the Catalog and itch.io), as X.Y.Z
CURRENT=${LAST_TAG#v}
[ -n "$CURRENT" ] || CURRENT=$(sed -n 's/^version=//p' src/pdxinfo)
IFS=. read -r MAJOR MINOR PATCH <<< "$CURRENT"
MAJOR=${MAJOR:-0}; MINOR=${MINOR:-0}; PATCH=${PATCH:-0}
case "$BUMP" in
    major) NEXT="$((MAJOR + 1)).0.0" ;;
    minor) NEXT="$MAJOR.$((MINOR + 1)).0" ;;
    patch) NEXT="$MAJOR.$MINOR.$((PATCH + 1))" ;;
esac

if [ -n "$LAST_TAG" ]; then
    # GitHub's merge commits read "Merge pull request #N from owner/branch",
    # then a blank line and the pull request's title
    ENTRIES=$(git log --merges --first-parent --format='%s%x1f%b%x1e' "$LAST_TAG..HEAD" |
        awk 'BEGIN { RS = "\x1e"; FS = "\x1f" }
             match($1, /Merge pull request #[0-9]+/) {
                 n = substr($1, RSTART + 20, RLENGTH - 20)
                 title = $2; sub(/^[\n ]+/, "", title); sub(/\n.*/, "", title)
                 if (title == "") title = "(no title)"
                 printf "- %s (#%s)\n", title, n
             }')
    [ -n "$ENTRIES" ] || ENTRIES="- No pull requests merged since the last release."
else
    ENTRIES="- First release from GitHub; everything since version $CURRENT."
fi

BUILD=$(sed -n 's/^buildNumber=//p' src/pdxinfo)
BUILD=$((${BUILD:-0} + 1))
sed -e "s/^version=.*/version=$NEXT/" -e "s/^buildNumber=.*/buildNumber=$BUILD/" src/pdxinfo > src/pdxinfo.new
mv src/pdxinfo.new src/pdxinfo

{
    echo "# Changelog"
    echo
    echo "## v$NEXT ($(date -u +%Y-%m-%d))"
    echo
    echo "$ENTRIES"
    if [ -f CHANGELOG.md ]; then
        echo
        # the earlier releases, without the header above
        sed -n '/^## /,$p' CHANGELOG.md
    fi
} > CHANGELOG.md.new
mv CHANGELOG.md.new CHANGELOG.md

echo "$NEXT"
