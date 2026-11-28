# Re-Review

Use this when the user already reviewed the PR (`reviewedBefore: true` in the script output, or the user says so) or when the user has unresolved threads on it.

## 1. Read only what changed

Review the new commits, not the whole PR again. Find the commit the user last reviewed (`<user>` is the current login: `GH_HOST={{host}} gh api user --jq .login`):

```
GH_HOST={{host}} gh api repos/<owner>/<repo>/pulls/<number>/reviews --paginate --jq '.[] | select(.user.login == "<user>" and .state != "PENDING") | .commit_id'
```

The last line of the output is the commit the user last reviewed.

Then compare it with the current head:

```
GH_HOST={{host}} gh api repos/<owner>/<repo>/compare/<last-reviewed-sha>...<head-sha>
```

Apply the normal review to that diff. Two cases need the full PR diff instead:
- The compare call fails because the last reviewed commit no longer exists (force push).
- The author merged the base branch into the PR: the compare then also holds unrelated base changes. Keep only the files that are in the PR diff (`gh pr diff <number> --repo <repo> --name-only`).

## 2. Check what happened to the earlier comments

Fetch the review threads with their ids and comments:

```
query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) {
      reviewThreads(first: 100) {
        pageInfo { hasNextPage endCursor }
        nodes {
          id isResolved isOutdated path line
          comments(first: 20) { nodes { author { login } body createdAt commit { oid } } }
        }
      }
    }
  }
}
```

Run it with `gh api graphql -f query=... -f owner=<owner> -f name=<name> -F number=<number>`, and page with `after` when `hasNextPage` is true. Prefer putting the whole query in single quotes on one line, for example:

```
GH_HOST={{host}} gh api graphql -f query='query($owner: String!, $name: String!, $number: Int!) { repository(owner: $owner, name: $name) { pullRequest(number: $number) { reviewThreads(first: 100) { pageInfo { hasNextPage endCursor } nodes { id isResolved isOutdated path line comments(first: 20) { nodes { author { login } body createdAt commit { oid } } } } } } } }' -f owner=<owner> -f name=<name> -F number=<number>
```

A thread belongs to the user when its first comment's author is the user. Then:
- Read the commits after the user's last review and compare them with each of the user's threads.
- Mark each earlier comment as **Addressed** (cite the commit or the changed line), **Not addressed**, or **Unclear** (e.g. the author replied but the code did not change). Do not trust `isResolved`, `isOutdated`, or a reply alone; check the code.

Show one line per earlier comment with its status and the evidence, in the `Previous comments` part of the draft.

If every earlier comment is Addressed and there are no new comments, say so explicitly and propose the approval. If some earlier comments are Not addressed, say that instead and do not propose an approval unless the user asks for it.

## 3. Resolve addressed threads before approving

When an earlier comment of the user is **Addressed** and its thread is still unresolved, resolve the conversation before the approval is submitted:

1. Resolve only the user's own threads that you verified as Addressed in the code. Leave Not addressed and Unclear threads open, and never resolve threads started by other reviewers.
2. Use the GraphQL mutation `resolveReviewThread(input: {threadId: "<id>"})` through `gh api graphql` (with `GH_HOST={{host}}`). Take the thread `id` from the query above.
3. Resolve first, then post the review. Report which threads were resolved.

Resolving is a write on the PR, so it follows the same rule as comments: list the threads in the message shown to the user and run the mutation only after the user confirms.
