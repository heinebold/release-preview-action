# release-preview-action

A composite action for repositories cut by
[semantic-release](https://github.com/semantic-release/semantic-release):
on every PR it dry-runs the release analyzer against GitHub's merge ref
(the "if merged now" tree) and applies the verdict as **one exclusive
label** — `release: major` / `release: minor` / `release: patch` /
`release: none` — with the exact next version in the step summary.
`release: none` is applied explicitly, so a none verdict stays
distinguishable from "not analyzed".

It exists to be shared between repos with different release configs and
different package managers; each repo keeps its own `release.config.mjs`
and its own pinned `semantic-release` — the action only runs the
repo-local toolchain.

## Usage

Per-PR preview:

```yaml
on: [pull_request]
permissions:
  contents: read
  pull-requests: write
  issues: write # creating the four labels the first time
jobs:
  preview:
    # Fork PRs cannot be labeled by their own read-only run.
    if: github.event.pull_request.head.repo.fork == false
    runs-on: ubuntu-latest
    steps:
      - uses: heinebold/release-preview-action@main
        with:
          pr-number: ${{ github.event.pull_request.number }}
          head-branch: ${{ github.event.pull_request.head.ref }}
          expected-head-sha: ${{ github.event.pull_request.head.sha }}
          package-manager: npm
```

Post-release re-anchor (all open PRs shift when the last-release tag
moves — see *Why a refresh pass is needed* below):

```yaml
on:
  workflow_run:
    workflows: [CI]
    types: [completed]
    branches: [main]
jobs:
  refresh:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: write
      issues: write
    steps:
      - name: Re-anchor every open PR
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
        run: |
          for row in $(gh pr list --state open --base main --limit 200 \
              --json number,headRefName,headRefOid --jq '.[] | @base64'); do
            fields="$(echo "$row" | base64 -d)"
            # set -- $fields etc.; see your repo's refresh workflow
          done
```

(Loop body: one `uses:` of the action per PR with `continue-on-error:
true`, so one conflicted or unanalyzable PR warns instead of failing the
refresh.)

## Why a refresh pass is needed

semantic-release pushes its tag with `GITHUB_TOKEN`, and events created
by that token start no workflow runs — so a release moves the
last-release anchor that every open PR's verdict was computed against,
with nothing re-triggering those PRs. The refresh workflow runs on the
`workflow_run` completion of the CI run that released, asks whether a
release tag now points at that run's head SHA, and re-analyzes every
open PR against the new anchor. `continue-on-error: true` on the action
call keeps one broken PR (e.g. a conflicted merge ref) from failing the
whole pass; the label-sync's exit 3 (raced head) is green by design and
the newer run owns the verdict.

## Requirements

- `semantic-release` and `@semantic-release/commit-analyzer` in the
  repo's devDependencies — the dry-run runs the repo's pinned versions
  (`npx --no-install` / `pnpm exec`), never an ad-hoc registry download.
- pnpm repos: a `packageManager` field in package.json (pnpm/action-setup
  reads the version from it).
- Caller workflow permissions: `pull-requests: write` (label writes) and
  `issues: write` (creating the four labels the first time).
- Fork PRs can only be labeled by a refresh pass that runs on main —
  their own runs carry a read-only token and must skip (the `if:` above).

## Inputs

| input | default | description |
|---|---|---|
| `pr-number` | — | PR to analyze and label (required) |
| `head-branch` | — | PR head branch, the analyzer's stand-in branch (required) |
| `expected-head-sha` | — | head SHA the label write must still find (required) |
| `package-manager` | `npm` | `npm` or `pnpm`, matching the repo's lockfile |
| `node-version` | `26` | for actions/setup-node |
| `tag-prefix` | `v` | the repo's semantic-release tagFormat |
| `token` | `github.token` | token for gh label writes |

## Outputs

| output | description |
|---|---|
| `preview-type` | `major` / `minor` / `patch` / `none` |
| `preview-version` | the `X.Y.Z` the merge would cut (empty for none) |

## Exit semantics

A failed analysis (semantic-release errors without a verdict) fails the
step — it must not masquerade as "releases nothing". The label sync's
exit 3 (head moved during the analysis) is treated as success inside the
action. Invocation-level failures inside a refresh loop should be
tolerated with `continue-on-error: true`.
