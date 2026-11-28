#!/usr/bin/env bash
set -euo pipefail

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
failures=0

base='{
  "number": 1, "title": "t", "url": "u", "isDraft": false, "headRefOid": "head",
  "author": {"login": "other"},
  "assignees": {"nodes": []},
  "reviewRequests": {"nodes": []},
  "reviews": {"nodes": []},
  "comments": {"nodes": []},
  "commits": {"nodes": [{"commit": {"oid": "head", "committedDate": "2026-01-02T00:00:00Z"}}]}
}'

check() {
  local name="$1" expected="$2" edit="$3" count
  count="$(jq "$edit" <<<"$base" |
    jq -c --arg me me --arg repo o/r --argjson teams '["o/mine"]' -f "$dir/pending-filter.jq" | wc -l | tr -d ' ')"
  if [ "$count" = "$expected" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name (expected $expected, got $count)"
    failures=$((failures + 1))
  fi
}

check "no relation to the user" 0 '.'
check "assignee" 1 '.assignees.nodes = [{"login": "me"}]'
check "direct review request" 1 '.reviewRequests.nodes = [{"requestedReviewer": {"__typename": "User", "login": "me"}}]'
check "request to another user" 0 '.reviewRequests.nodes = [{"requestedReviewer": {"__typename": "User", "login": "x"}}]'
check "request to the user team" 1 '.reviewRequests.nodes = [{"requestedReviewer": {"__typename": "Team", "slug": "mine", "organization": {"login": "o"}}}]'
check "request to another team" 0 '.reviewRequests.nodes = [{"requestedReviewer": {"__typename": "Team", "slug": "other", "organization": {"login": "o"}}}]'
check "same team slug in another org" 0 '.reviewRequests.nodes = [{"requestedReviewer": {"__typename": "Team", "slug": "mine", "organization": {"login": "z"}}}]'
check "draft" 0 '.assignees.nodes = [{"login": "me"}] | .isDraft = true'
check "authored by the user" 0 '.assignees.nodes = [{"login": "me"}] | .author.login = "me"'
check "reviewed an older commit" 1 '.reviews.nodes = [{"state": "COMMENTED", "author": {"login": "me"}, "commit": {"oid": "old"}}]'
check "reviewed an older commit, review submitted after the last commit date" 1 '.reviews.nodes = [{"state": "COMMENTED", "author": {"login": "me"}, "commit": {"oid": "old"}, "submittedAt": "2026-01-03T00:00:00Z"}]'
check "reviewed the current head" 0 '.assignees.nodes = [{"login": "me"}] | .reviews.nodes = [{"state": "APPROVED", "author": {"login": "me"}, "commit": {"oid": "head"}}]'
check "reviewed an old commit and the head" 0 '.reviews.nodes = [{"state": "COMMENTED", "author": {"login": "me"}, "commit": {"oid": "old"}}, {"state": "APPROVED", "author": {"login": "me"}, "commit": {"oid": "head"}}]'
check "review whose commit no longer exists" 1 '.reviews.nodes = [{"state": "COMMENTED", "author": {"login": "me"}, "commit": null}]'
check "commented after the last commit" 0 '.assignees.nodes = [{"login": "me"}] | .comments.nodes = [{"createdAt": "2026-01-03T00:00:00Z", "author": {"login": "me"}}]'
check "commented before the last commit" 1 '.assignees.nodes = [{"login": "me"}] | .comments.nodes = [{"createdAt": "2026-01-01T00:00:00Z", "author": {"login": "me"}}]'
check "only a pending review draft" 0 '.reviews.nodes = [{"state": "PENDING", "author": {"login": "me"}, "commit": {"oid": "old"}}]'
check "pending review draft plus assignee" 1 '.assignees.nodes = [{"login": "me"}] | .reviews.nodes = [{"state": "PENDING", "author": {"login": "me"}, "commit": {"oid": "old"}}]'
check "review by someone else on the head" 1 '.assignees.nodes = [{"login": "me"}] | .reviews.nodes = [{"state": "APPROVED", "author": {"login": "x"}, "commit": {"oid": "head"}}]'
check "review of someone else on the head does not hide a request" 1 '.reviewRequests.nodes = [{"requestedReviewer": {"__typename": "User", "login": "me"}}] | .reviews.nodes = [{"state": "APPROVED", "author": {"login": "x"}, "commit": {"oid": "head"}}]'
check "bot reviewer request" 0 '.reviewRequests.nodes = [{"requestedReviewer": {"__typename": "Bot"}}]'
check "null requested reviewer" 0 '.reviewRequests.nodes = [{"requestedReviewer": null}]'
check "deleted author" 1 '.assignees.nodes = [{"login": "me"}] | .author = null'

exit "$failures"
