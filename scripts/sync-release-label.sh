#!/usr/bin/env bash
# Usage: sync-release-label.sh <pr-number> <expected-head-sha>
# Env: PREVIEW_TYPE (major|minor|patch|none), GH_TOKEN
#
# Applies the release preview verdict as ONE exclusive label. Only the
# four owned labels are ever created, added or removed; every other label
# on the PR stays untouched. Raced analyses write nothing: if the PR's
# head moved since the dry-run, the newer analysis owns the label. Exit
# codes: 0 = labeled, 3 = skipped (head moved), anything else = failure.
set -eu

PR_NUMBER=$1
EXPECTED_SHA=$2

OWNED=("release: major" "release: minor" "release: patch" "release: none")
COLORS=(b60205 d93f0b 1d76db cccccc)
DESCRIPTIONS=(
  "Would cut a major version if merged"
  "Would cut a minor version if merged"
  "Would cut a patch version if merged"
  "Would release nothing if merged"
)

# Label CRUD lives under the Issues permission: pull-requests covers
# adding/removing a label on a PR, but CREATING the four release: labels
# needs issues: write — hence both in the caller workflow.
for i in "${!OWNED[@]}"; do
  gh label create "${OWNED[$i]}" \
    --color "${COLORS[$i]}" \
    --description "${DESCRIPTIONS[$i]}" >/dev/null 2>&1 || true
done

CURRENT=$(gh pr view "$PR_NUMBER" --json headRefOid --jq .headRefOid)
if [ "$CURRENT" != "$EXPECTED_SHA" ]; then
  echo "head moved during analysis ($EXPECTED_SHA -> $CURRENT); skipping label write" >&2
  exit 3
fi

TARGET="release: ${PREVIEW_TYPE:?PREVIEW_TYPE missing}"
HAVE=$(gh pr view "$PR_NUMBER" --json labels --jq '[.labels[].name] | .[]' || true)
for LABEL in "${OWNED[@]}"; do
  if [ "$LABEL" != "$TARGET" ] && printf '%s\n' "$HAVE" | grep -qxF "$LABEL"; then
    gh pr edit "$PR_NUMBER" --remove-label "$LABEL" >/dev/null
  fi
done
gh pr edit "$PR_NUMBER" --add-label "$TARGET" >/dev/null

echo "labeled #$PR_NUMBER: $TARGET" >&2
