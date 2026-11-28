# Draft Format and Actions

How the draft is presented to the user and which actions are offered. To change the layout or the actions, edit this file only; the workflow in `SKILL.md` needs no changes.

Every question about a PR must carry its own context in the same message, because the user cannot see your earlier reasoning. Never ask "Should I approve?" on its own.

The comments are the point of the message. Put them first, one block each, separated by blank lines, so each one can be read, approved, or rejected on its own. Never merge them into a paragraph and never bury them under context. Context goes in a short header and a short footer.

Each comment block has:
- A number and a one-line title that names the problem (not just "Issue").
- `File:` the file and line (or range).
- `Severity:` **Blocker** (should be fixed before merging) or **Optional** (preference or suggestion).
- `Comment:` the exact text that will be posted, in English, following `references/comment-style.md`. Put a suggested fix in a code block under it.

Use this body:

````
## `repo#123` - Title (author)
https://{{host}}/<owner>/<repo>/pull/123 - CI: passing / failing (<check names>) / pending - Head: `abc1234`

Previous comments (re-review only, see references/re-review.md):
- `path/to/old.ts:9` - Not addressed
- `path/to/file.py:42` - Addressed in `def5678`

## Proposed comments (2)

### 1. Possible KeyError on missing key
File: `path/to/file.py:42`
Severity: Blocker
Comment:
> I believe this could raise a KeyError if `key` isn't present. Can we use `.get()` with a default here?

### 2. Missing authorization check
File: `path/to/other.ts:17`
Severity: Blocker
Comment:
> I'm worried this endpoint mutates `account` without checking the caller's permissions. Would it make sense to add the check before the update?

---
Considered 7 candidates, dropped 5 under the confidence bar.
Skimmed only: `package-lock.json`, `generated/schema.ts`.
````

Show the head SHA short; keep the full one for the posting step. Number the comments so the user can answer "drop 2" or "edit 1".

With no comments, replace the list with "No new comments." and state whether you propose to approve and why.

Ask with the `ask_user` tool, putting the full body inside the form `message`, because text written before a question can be hidden by the UI. Use a multi-select array field for the actions.

The actions to offer. Offer only those that apply:
- **Post comments** - when there is at least one comment.
- **Resolve addressed threads** - when a re-review has the user's own threads verified as Addressed and still unresolved.
- **Approve** - only when no earlier comment is Not addressed, no draft comment is a blocker, and CI is not failing. If some earlier comments are Not addressed or CI fails, say that instead and do not offer it unless the user asks.
- **Request changes** - only when a draft comment is a confirmed bug, security issue, or data-loss risk. Everything else is a comment, or an approval with comments. Approve and Request changes exclude each other; if both are selected, ask which one.
- **Don't post anything** - overrides every other selection.

Mark the action that fits the situation as "(Recommended)". Free text means the user wants the draft revised (drop, edit, or add comments, by number).
