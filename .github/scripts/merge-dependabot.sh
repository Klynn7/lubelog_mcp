#!/usr/bin/env bash
# Merges open Dependabot NuGet PRs that are minor/patch updates and passed every check, then starts
# the image build. Anything else is left open for a person.
set -euo pipefail

: "${GITHUB_REPOSITORY:?}"
R="repos/${GITHUB_REPOSITORY}"
CHECKS=(build.yml docker.yml)   # both must have passed on the PR's newest commit
merged=0

prs=$(gh api "$R/pulls?state=open&base=main&per_page=100" | jq -c --arg r "$GITHUB_REPOSITORY" '
  .[] | select(.user.login == "dependabot[bot]" and .head.repo.full_name == $r and (.draft | not)
               and (.head.ref | startswith("dependabot/nuget/"))) | {n: .number, sha: .head.sha}')

while read -r pr; do
  [ -n "$pr" ] || continue
  n=$(jq -r .n <<<"$pr"); sha=$(jq -r .sha <<<"$pr")
  skip() { echo "::notice::PR #$n left open: $1"; }

  commits=$(gh api "$R/pulls/$n/commits?per_page=100")
  if ! jq -e 'all(.[]; .author.login == "dependabot[bot]" and .commit.verification.verified)' <<<"$commits" >/dev/null; then
    skip "it has commits that aren't from Dependabot"; continue
  fi
  if ! gh api "$R/pulls/$n/files?per_page=100" | jq -e 'length > 0 and all(.[]; .status == "modified" and (.filename | test("^LubeLogMCP/[^/]+\\.csproj$")))' >/dev/null; then
    skip "it changes more than the project file"; continue
  fi
  types=$(jq -r '.[].commit.message' <<<"$commits" | sed -n 's/^ *update-type: *version-update:semver-//p' | sort -u)
  if [ -z "$types" ] || grep -qvxE 'minor|patch' <<<"$types"; then
    skip "not a minor or patch update (${types:-unknown})"; continue
  fi
  ok=1
  for wf in "${CHECKS[@]}"; do
    result=$(gh api "$R/actions/workflows/$wf/runs?head_sha=$sha&event=pull_request&per_page=1" --jq '.workflow_runs[0].conclusion // "missing"')
    [ "$result" = success ] || { skip "$wf is $result"; ok=0; break; }
  done
  [ "$ok" = 1 ] || continue

  # sha= makes GitHub refuse the merge if the PR changed after it was checked.
  if gh api -X PUT "$R/pulls/$n/merge" -f merge_method=merge -f sha="$sha" --silent; then
    echo "Merged PR #$n"; merged=1
  else
    echo "::warning::PR #$n passed its checks but GitHub refused the merge (conflict?)"
  fi
done <<<"$prs"

# Merges made with the workflow token don't trigger push workflows, so start the image build here.
if [ "$merged" = 1 ]; then
  gh api -X POST "$R/actions/workflows/docker.yml/dispatches" -f ref=main --silent
  echo "Started the image build."
fi
