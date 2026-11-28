# Finding PRs That Need Review

Use this flow when the user asks something like "Vê se temos PRs por fazer", "temos PRs por ver?", "do I have PRs to review?", or "any pending code reviews?" without naming a specific PR. This flow targets the configured GitHub host (`{{host}}`).

Load the code-review skill before running any `gh` command for such a request. Never fall back to `gh pr list` in the current repo: it only sees that repo on the default host, not every PR the user is involved in on `{{host}}`.

## 1. List pending PRs

Run `scripts/pending-reviews.sh` from this skill's directory (the one that holds `SKILL.md`), by absolute path, from any working directory. It targets `{{host}}` through `GH_HOST`, using the `gh` login of the current user. It prints one JSON object per PR that needs a review, sorted by repo and number.

The script searches for PRs the user is involved in, PRs where the user's review is requested, and PRs where one of the user's teams is requested (it reads the teams from `gh api user/teams`, so the `gh` token needs the `read:org` scope; without it, team requests are not found). Each of the three searches returns at most 100 PRs. The script fetches each PR in one GraphQL call, up to 8 in parallel, and prints `warning: skipped <repo>#<number>` on stderr for a PR it could not read.

A PR needs a review when all of these hold:
- It is open, not a draft, and not authored by the user.
- The user is an assignee, a requested reviewer (directly or through a team), or has submitted a review before. A pending, unsubmitted review does not count.
- The user has not already reviewed the current head commit (a submitted review whose commit is the head) and has not left a PR comment since the last commit's `committedDate`.

Each object has `repo`, `number`, `title`, `url`, `author`, `lastCommit`, `headSha`, `assignee`, `reviewRequested`, and `reviewedBefore`. `reviewedBefore: true` means a re-review. The PR comment check compares timestamps, so a comment of the user counts as "seen" only when it is newer than the last commit's `committedDate`; an author who committed locally before the user's comment and pushed after it can hide a new push from this check.

If the script prints nothing, tell the user there are no pending reviews and stop.

If `gh` is blocked or unauthenticated, tell the user which command failed and ask how to proceed. Posting approved comments is a write (see `SKILL.md`).

The filter logic lives in `scripts/pending-filter.jq`. After changing it, run `scripts/test-pending-filter.sh`.

## 2. Present the list and let the user choose

The user must see the PRs before deciding. Never ask "review all of them?" or "which ones?" without the list in the same message.

Put the full list inside the question itself, not only in text before it, because text written before a question can be hidden by the UI. One entry per PR:

```
1. repo#number - title (author) - assignee/reviewer - new review / re-review after new commits
   https://{{host}}/<owner>/<repo>/pull/<number>
```

Include each PR's full `url` from the script output so the user can open it directly.

Then ask with the `ask_user` tool:

- **More than one PR:** show a multi-select picker (multi-select array field) with one option per PR, so the user ticks the ones to review. Option label `repo#number`, description with the title, author, and whether it is a re-review. Add one "All of them" option at the top. The user may select any subset, or answer with their own text to skip all.
- **Exactly one PR:** ask a plain yes/no ("Review `repo#number`?") instead of a picker.

Do not start reviewing until the user answers.

## 3. Review each selected PR

For each selected PR, follow "Gather Context" and the Confirm-Before-Posting Loop in `SKILL.md`. For a re-review (`reviewedBefore: true`), also follow `re-review.md`.
