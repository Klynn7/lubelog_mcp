#!/usr/bin/env bash
# Opens an issue when the upstream repo has commits this fork doesn't. Never merges anything.
# One issue per upstream commit: if any issue, open or closed, already names the newest upstream
# commit, nothing happens, so closing an issue means "seen, not interested".
set -euo pipefail

: "${UPSTREAM:?}" "${GITHUB_REPOSITORY:?}" "${ASSIGNEE:?}"
TITLE="Upstream has new commits"

git fetch --quiet --no-tags "https://github.com/${UPSTREAM}" HEAD
head=$(git rev-parse FETCH_HEAD)
behind=$(git rev-list --count "HEAD..${head}")
echo "${UPSTREAM} is at ${head}; commits not in this fork: ${behind}"
[ "$behind" -gt 0 ] || exit 0

issues=$(gh issue list --repo "$GITHUB_REPOSITORY" --state all --limit 200 \
  --search "in:title \"${TITLE}\"" --json number,state,body)
if jq -e --arg h "$head" 'any(.[]; .body | contains($h))' <<<"$issues" >/dev/null; then
  echo "Already reported."
  exit 0
fi

body=$(mktemp)
{
  echo "\`${UPSTREAM}\` has ${behind} commit(s) that aren't in this fork."
  echo
  # In a code block, so @names and #numbers in upstream commit messages don't notify or link anyone.
  echo '```'
  git log --no-merges --max-count=50 --format='%h %cs %s' "HEAD..${head}" | tr -d '`'
  echo '```'
  echo
  echo "Upstream history: https://github.com/${UPSTREAM}/commits/${head}"
  echo
  echo "Merge what's useful, or close this issue to ignore these commits."
} >"$body"

open=$(jq -r '[.[] | select(.state == "OPEN")][0].number // empty' <<<"$issues")
if [ -n "$open" ]; then
  gh issue edit "$open" --repo "$GITHUB_REPOSITORY" --body-file "$body"
  gh issue comment "$open" --repo "$GITHUB_REPOSITORY" --body "More upstream commits; the list above is updated (${behind} total)."
else
  gh issue create --repo "$GITHUB_REPOSITORY" --title "$TITLE" --assignee "$ASSIGNEE" --body-file "$body"
fi
