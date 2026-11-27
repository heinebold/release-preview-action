#!/usr/bin/env bash
# Usage: release-preview.sh <head-branch> <merge-sha>
# Env: PM (npm|pnpm), TAG_PREFIX (default: v)
#
# The release preview's dry-run core: reports which version the merge
# SHA would cut and of which type. Everything human-readable goes to
# stderr; stdout is exactly two eval-able lines: PREVIEW_TYPE
# (major|minor|patch|none) and PREVIEW_VERSION (empty for none).
#
# The repo's own pinned semantic-release must be installed (the caller
# runs npm ci / pnpm install first); npx --no-install / pnpm exec refuse
# to fall back to an ad-hoc registry version.
set -eu

BRANCH=$1
MERGE_SHA=$2
PM=${PM:-npm}
TAG_PREFIX=${TAG_PREFIX:-v}
LOG=$(mktemp)

# Making the merge SHA the named head branch plus exporting GITHUB_REF is
# what lets the analyzer run at all: env-ci derives prBranch/branch from
# GITHUB_REF even under --no-ci, and ciBranch must match --branches.
# semantic-release refuses PR-triggered runs (its isPr reads
# GITHUB_EVENT_NAME, no GITHUB_REF trick dodges it) and its verifyAuth
# push --dry-run would hit origin with the job token and a 403. --no-ci
# clears the first, --repositoryUrl . clears the second so ls-remote
# --heads and tag --merged see the stand-in branch. Sans stand-in AND
# GITHUB_REF the run degrades to a silent branch-mismatch no-verdict.
export GITHUB_REF="refs/heads/$BRANCH"
git branch -f "$BRANCH" "$MERGE_SHA"

set +e
if [ "$PM" = pnpm ]; then
  pnpm exec semantic-release --dry-run --no-ci \
    --repositoryUrl . \
    --branches "$BRANCH" \
    --plugins @semantic-release/commit-analyzer >"$LOG" 2>&1
else
  npx --no-install semantic-release --dry-run --no-ci \
    --repositoryUrl . \
    --branches "$BRANCH" \
    --plugins @semantic-release/commit-analyzer >"$LOG" 2>&1
fi
SR=$?
set -e
cat "$LOG" >&2

VERSION=$(grep -oE 'next release version is [0-9]+\.[0-9]+\.[0-9]+' "$LOG" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)

# A computed version counts as success even on odd exit codes; a failed
# analysis must not masquerade as "releases nothing".
if [ -z "$VERSION" ] && [ "$SR" -ne 0 ]; then
  echo "semantic-release dry-run failed without a version" >&2
  exit 1
fi

LAST=$(git describe --tags --abbrev=0 --match "$TAG_PREFIX*" 2>/dev/null | sed "s/^$TAG_PREFIX//" || true)
if [ -n "$VERSION" ]; then
  TYPE=patch
  if [ -n "$LAST" ] && [ "${VERSION%.*}" != "${LAST%.*}" ]; then TYPE=minor; fi
  if [ -n "$LAST" ] && [ "${VERSION%%.*}" != "${LAST%%.*}" ]; then TYPE=major; fi
  echo "Would release $TAG_PREFIX$VERSION ($TYPE), following the last release${LAST:+ $TAG_PREFIX}$LAST." >&2
else
  TYPE=none
  echo "No release would be created: no feat/fix/perf commits since the last release${LAST:+ $TAG_PREFIX}$LAST." >&2
fi

echo "PREVIEW_TYPE=$TYPE"
echo "PREVIEW_VERSION=$VERSION"
