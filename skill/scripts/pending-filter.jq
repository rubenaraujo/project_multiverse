select(.isDraft | not)
| select(.author.login != $me)
| .headRefOid as $head
| (.commits.nodes | last | .commit.committedDate) as $lastCommit
| any(.assignees.nodes[]; .login == $me) as $assignee
| any(
    .reviewRequests.nodes[].requestedReviewer | select(. != null);
    if .__typename == "Team"
    then ("\(.organization.login)/\(.slug)") as $team | any($teams[]; . == $team)
    else .login == $me
    end
  ) as $requested
| [.reviews.nodes[] | select(.author.login == $me and .state != "PENDING")] as $myReviews
| ($myReviews | length > 0) as $reviewedBefore
| (
    any($myReviews[]; .commit.oid == $head)
    or any(.comments.nodes[]; .author.login == $me and .createdAt > $lastCommit)
  ) as $actedSinceCommit
| select(($assignee or $requested or $reviewedBefore) and ($actedSinceCommit | not))
| {
    repo: $repo,
    number,
    title,
    url,
    author: .author.login,
    lastCommit: $lastCommit,
    headSha: $head,
    assignee: $assignee,
    reviewRequested: $requested,
    reviewedBefore: $reviewedBefore
  }
