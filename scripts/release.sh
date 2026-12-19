#!/bin/bash
# Cut a release: bump "version" in manifest.json, add a CHANGELOG.md section
# listing the commits since the last tag, commit, and tag vX.Y.Z.
# Users pick releases up with `omarchy plugin update <id>`.
#
# Usage: scripts/release.sh <patch|minor|major|X.Y.Z> [--push] [--dry-run]
set -euo pipefail

cd "$(dirname "$0")/.."

usage() { echo "Usage: scripts/release.sh <patch|minor|major|X.Y.Z> [--push] [--dry-run]" >&2; exit 1; }

bump="" push=0 dry=0
for arg in "$@"; do
  case "$arg" in
    --push) push=1 ;;
    --dry-run) dry=1 ;;
    -h|--help) usage ;;
    *) [[ -z $bump ]] || usage; bump=$arg ;;
  esac
done
[[ -n $bump ]] || usage

current=$(jq -r .version manifest.json)
[[ $current =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || { echo "release: manifest version '$current' is not X.Y.Z" >&2; exit 1; }
major=${BASH_REMATCH[1]} minor=${BASH_REMATCH[2]} patch=${BASH_REMATCH[3]}

case "$bump" in
  patch) next="$major.$minor.$((patch + 1))" ;;
  minor) next="$major.$((minor + 1)).0" ;;
  major) next="$((major + 1)).0.0" ;;
  *)
    [[ $bump =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || usage
    next=$bump
    ;;
esac

tag="v$next"
git rev-parse -q --verify "refs/tags/$tag" >/dev/null && { echo "release: tag $tag already exists" >&2; exit 1; }

if (( ! dry )); then
  [[ -z $(git status --porcelain) ]] || { echo "release: commit or stash your changes first" >&2; exit 1; }
  branch=$(git branch --show-current)
  [[ $branch == main ]] || { echo "release: on '$branch'; releases are cut from main" >&2; exit 1; }
fi

if command -v omarchy >/dev/null; then
  omarchy plugin validate . || { echo "release: manifest validation failed" >&2; exit 1; }
fi

last=$(git describe --tags --abbrev=0 2>/dev/null || true)
range=${last:+$last..}HEAD
notes=$(git log --no-merges --pretty='- %s' $range | grep -v -E '^- Release v[0-9]' || true)
[[ -n $notes ]] || notes="- Maintenance release"

echo "Releasing $current -> $next ($tag)"
echo "$notes"
(( dry )) && { echo "(dry run: nothing changed)"; exit 0; }

# Change only the version line so the manifest keeps its formatting.
sed -i -E "0,/\"version\": *\"[^\"]*\"/s//\"version\": \"$next\"/" manifest.json
[[ $(jq -r .version manifest.json) == "$next" ]] || { echo "release: failed to update manifest.json" >&2; exit 1; }

{
  echo "# Changelog"
  echo
  echo "## $tag — $(date +%Y-%m-%d)"
  echo
  echo "$notes"
  if [[ -f CHANGELOG.md ]]; then
    echo
    tail -n +2 CHANGELOG.md | sed '1{/^$/d}'
  fi
} > CHANGELOG.md.new
mv CHANGELOG.md.new CHANGELOG.md

git add manifest.json CHANGELOG.md
git commit -q -m "Release $tag"
git tag -a "$tag" -m "Release $tag"
echo "Committed and tagged $tag"

if (( push )); then
  git push origin main "$tag"
else
  echo "Push with: git push origin main $tag"
fi
