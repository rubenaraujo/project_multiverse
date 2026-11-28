#!/usr/bin/env bash
set -euo pipefail

[ -n "${GH_HOST:-}" ] && export GH_HOST
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export dir
me="${1:-$(gh api user --jq .login)}"
export me

teams="$(gh api user/teams --paginate --jq '[.[] | "\(.organization.login)/\(.slug)"]' 2>/dev/null | jq -sc 'add // []')" || teams='[]'
export teams

search() {
  gh search prs "$@" --state=open --limit 100 \
    --json number,repository,author,isDraft \
    --jq '.[] | select(.isDraft | not) | select(.author.login != "'"$me"'") | "\(.repository.nameWithOwner) \(.number)"'
}

query='query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) {
      number title url isDraft headRefOid
      author { login }
      assignees(first: 20) { nodes { login } }
      reviewRequests(first: 50) {
        nodes { requestedReviewer { __typename ... on User { login } ... on Team { slug organization { login } } } }
      }
      reviews(last: 100) { nodes { state author { login } commit { oid } } }
      comments(last: 100) { nodes { createdAt author { login } } }
      commits(last: 1) { nodes { commit { committedDate } } }
    }
  }
}'
export query

check_pr() {
  set -o pipefail
  local repo="${1:-}" number="${2:-}"
  [ -n "$number" ] || return 0
  gh api graphql -f query="$query" -f owner="${repo%/*}" -f name="${repo#*/}" -F number="$number" \
    --jq .data.repository.pullRequest |
    jq -c --arg me "$me" --arg repo "$repo" --argjson teams "$teams" -f "$dir/pending-filter.jq" ||
    echo "warning: skipped $repo#$number" >&2
}
export -f check_pr

{
  search --involves="$me"
  search --review-requested="$me"
  jq -r '.[]' <<<"$teams" | while read -r team; do
    search "team-review-requested:$team" || echo "warning: team search failed for $team" >&2
  done
} | sort -u | xargs -n 2 -P 8 bash -c 'check_pr "$@"' _ | jq -sc 'sort_by(.repo, .number) | .[]'
