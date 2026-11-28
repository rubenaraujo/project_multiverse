---
name: code-review
description: "Code review workflow for any repo - high-confidence, high-signal PR review philosophy plus a mandatory confirm-before-posting loop. Use when the user asks about pending PRs or reviews (e.g. 'temos PRs por ver?', 'vê se temos PRs por fazer', 'do I have PRs to review?') or wants to review a specific PR. Finding pending PRs works against the signed-in GitHub host."
---

# Code Review

This skill defines how to review a pull request / diff in any repository: what to look for, what to ignore, how to write comments, and how to post them. The review itself is repo-agnostic - adapt the "Skip These" section of `references/review-rules.md` to whatever the target repo's CI/pre-commit/lint tooling already enforces. Only the discovery of pending PRs is tied to a single host.

Load these references when they apply:
- `references/review-rules.md` - always, before forming the review.
- `references/comment-style.md` - always, before drafting comments.
- `references/draft-format.md` - when presenting the draft for confirmation.
- `references/finding-prs.md` - the user asks about pending reviews without naming a PR.
- `references/re-review.md` - the user reviewed the PR before, or the PR has unresolved threads of the user.

**Hosts:** the commands below use `GH_HOST={{host}}`. For a PR on another host, use that PR's host.

**Prerequisite:** Before reviewing, check the target repo for its own conventions (`AGENTS.md`, `CONTRIBUTING.md`, `.github/copilot-instructions.md`, CI config) so you know what tooling already catches formatting/lint/type issues - don't duplicate that.

## Review Philosophy

- Only comment when you have HIGH CONFIDENCE (>80%) that a real issue exists
- Focus on actionable feedback, not observations
- Be critical of missing test cases
- Don't assume - validate against the actual code; don't trust the PR description blindly, look for evidence
- When reviewing text/docs, only comment on clarity if it's genuinely confusing or could cause errors - "could be clearer" is not "is confusing"
- If uncertain whether something is an issue, stay silent. False positives create noise and erode trust in the review

## Gather Context

Before forming opinions, collect (with `GH_HOST={{host}}`):

1. **Intent:** the PR title and description, and the Jira ticket when a key appears in the title, branch, or description. If a Jira/Atlassian MCP tool is available, read the ticket's acceptance criteria with it and check that the diff delivers them; otherwise ask the user for the criteria.
2. **CI state:** `gh pr checks <number> --repo <repo>`. Failing checks are not review comments (see Skip These in `references/review-rules.md`), but a red build changes what you can trust.
3. **Existing discussion:** the threads and comments other reviewers and bots (e.g. Copilot) already left. Do not repeat a point someone else made.
4. **The diff:** `gh pr diff <number> --repo <repo>`, then the surrounding code of every changed function. Note the PR's head SHA (`gh pr view <number> --repo <repo> --json headRefOid --jq .headRefOid`); the posting step needs it.

### Large PRs

When a PR changes more than about 20 files or 500 lines, list the files first (`gh pr diff <number> --repo <repo> --name-only`) and review in this order: logic, security-sensitive code, data access, then tests. Skim generated files, lockfiles, vendored code, and snapshots. Say in the draft which files you only skimmed.

## Review Rules

Read `references/review-rules.md` before reviewing. It holds the Priority Areas (what to flag) and the Skip These list (what to ignore). Apply every rule there, together with the Review Philosophy above.

## Writing Comments

Read `references/comment-style.md` before drafting any comment, summary, or reply. It defines the language, length, structure, GitHub suggestion blocks, and tone. Apply it to everything shown in the draft and posted to the PR.

## Confirm-Before-Posting Loop (Mandatory)

**Never post comments, resolve threads, or submit an approval without prior confirmation.** Always show the proposed actions first and get explicit approval, even for a single comment. Handle one PR at a time: draft, get approval, post, then move to the next PR.

### 1. Gather and draft

Follow Gather Context, then draft the candidate comments. Do not post anything yet. If zero issues clear the high-confidence bar, say so plainly rather than inventing filler comments.

### 2. Present the draft

Read `references/draft-format.md`. It defines the message body (PR, CI, head SHA, previous comments, comment list, skipped files), how to ask with `ask_user`, and which actions to offer (post comments, resolve threads, approve, request changes, don't post). Every question about a PR must carry its own context in the same message.

### 3. Iterate on feedback

If the user wants changes, revise and present the updated draft in the same shape until approved.

### 4. Post only after explicit approval

Run only the confirmed actions, in this order:

1. **Check the head SHA** (`gh pr view <number> --repo <repo> --json headRefOid --jq .headRefOid`). If it differs from the `Head` you showed, the PR changed while you waited: do not write anything yet. Re-read the new commits, re-check that each comment still points to a real line and each Addressed thread is still Addressed, tell the user what changed, and ask again.
2. **Resolve** the addressed threads (see `references/re-review.md`).
3. **Post one review**, when a comment or a decision (approve, request changes) was confirmed. It holds every comment and the decision, so the author gets one notification and the approval cannot land without its comments. Write the payload to a temporary file and run:

   ```
   GH_HOST={{host}} gh api --method POST repos/<owner>/<repo>/pulls/<number>/reviews --input <file>
   ```

   ```json
   {
     "commit_id": "<head SHA shown to the user>",
     "event": "COMMENT",
     "body": "",
     "comments": [
       {"path": "src/a.py", "line": 42, "side": "RIGHT", "body": "..."},
       {"path": "src/b.ts", "start_line": 10, "line": 14, "side": "RIGHT", "body": "..."}
     ]
   }
   ```

   `event` is `COMMENT`, `APPROVE`, or `REQUEST_CHANGES` (`REQUEST_CHANGES` needs a non-empty `body`). Use `start_line` and `line` for a multi-line range, `side: "LEFT"` for a removed line. Do not use `gh pr review --comment`: it posts a top-level comment, not inline ones.

   Every inline comment must point to a line that is part of the PR diff. The API rejects the whole review (HTTP 422) when one `path`/`line` is not in the diff, so check each comment against the diff before posting. A point about code outside the diff goes into the review `body` as `path:line - text` instead.
4. Report which threads were resolved, which comments were posted, the decision, and a link to the PR.

If `gh` is blocked or unauthenticated, tell the user exactly which command failed and ask how to proceed. Posting the review (the `POST` above) is a write: only run it after explicit user confirmation.

## Rules

- Respect repo-specific review conventions if the target repo documents its own (e.g., a `.github/copilot-instructions.md`) - treat those as authoritative overrides to the generic rules in `references/review-rules.md`
