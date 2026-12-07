#!/bin/bash
# Prepares a git release: writes the next version to VERSION and adds its
# entry, listing the pull requests merged since the last release, to the
# top of CHANGELOG.md. The "Cut release" GitHub Action runs this and opens
# the release pull request; merging it publishes the release (see
# "Releases" in README.md).
#
#   tools/cut_release.sh <patch|minor|major>
#
# The first release (no VERSION file yet) is 1.0.0 whatever the bump, and
# its entry just says so.
# Prints the new version.
set -euo pipefail
cd "$(dirname "$0")/.."

BUMP=${1:-}
case "$BUMP" in patch|minor|major) ;; *)
    echo "usage: tools/cut_release.sh <patch|minor|major>" >&2; exit 1 ;;
esac

if [ -f VERSION ]; then
    PREV=$(tr -d '[:space:]' < VERSION)
    IFS=. read -r MAJOR MINOR PATCH <<< "$PREV"
    case "$BUMP" in
        major) NEXT="$((MAJOR + 1)).0.0" ;;
        minor) NEXT="$MAJOR.$((MINOR + 1)).0" ;;
        patch) NEXT="$MAJOR.$MINOR.$((PATCH + 1))" ;;
    esac
    RANGE="v$PREV..HEAD"
else
    NEXT=1.0.0
    RANGE=
fi

# GitHub's merge commits read "Merge pull request #N from owner/branch",
# then a blank line and the pull request's title
if [ -z "$RANGE" ]; then
    ENTRIES="- First release of the git version."
else
    ENTRIES=$(git log --merges --first-parent --format='%s%x1f%b%x1e' "$RANGE" |
        awk 'BEGIN { RS = "\x1e"; FS = "\x1f" }
             match($1, /Merge pull request #[0-9]+/) {
                 n = substr($1, RSTART + 20, RLENGTH - 20)
                 title = $2; sub(/^[\n ]+/, "", title); sub(/\n.*/, "", title)
                 if (title == "") title = "(no title)"
                 printf "- %s (#%s)\n", title, n
             }')
fi
[ -n "$ENTRIES" ] || ENTRIES="- No pull requests merged since the last release."

{
    echo "# Changelog"
    echo
    echo "Releases of the git version of the game (bundle ID \`com.trent.chess.git\`)."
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

echo "$NEXT" > VERSION
echo "$NEXT"
