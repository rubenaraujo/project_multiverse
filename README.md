<p align="center"><img src="docs/logo.png" alt="Multiverse" width="128"></p>

<h1 align="center">Multiverse</h1>

<p align="center"><strong>Understand the change. Make the call.</strong></p>

Multiverse is a native macOS workspace for GitHub pull-request reviews. It brings your review queue, diffs, conversations and history together—and uses AI to help you understand changes and draft useful feedback, while you stay in control of what gets sent.

- **Get oriented faster.** Ask AI to walk through a change step by step, with claims checked against the code, or ask follow-up questions with the PR context in view.
- **Keep the review yours.** Review, edit, accept or drop suggested comments. Check your own comments against the code, and submit only when you’re ready.
- **Keep the whole review in reach.** See what needs attention, inspect diffs and CI, follow review threads, and tune rules for your repositories.

Built with a Node/TypeScript backend and a native SwiftUI app. Requires GitHub CLI and GitHub Copilot.

## Install (macOS app)

Requires macOS 14+ on Apple Silicon (the Liquid Glass look needs macOS 26; older versions fall back to standard materials).

1. Install the prerequisites: `brew install node gh jq`, then `gh auth login` (add `read:org` for team requests) and sign in to GitHub Copilot.
2. Download `Multiverse-<version>.dmg` from the Releases page, open it and drag **Multiverse** to **Applications**.
3. The app is ad-hoc signed, not notarized. On first launch right-click → **Open**, or run `xattr -dr com.apple.quarantine /Applications/Multiverse.app`.

The DMG is self-contained: the backend, the review skill and its dependencies are inside the app. Your rules edits, drafts and settings live in `~/.multiverse` (the rules are seeded from the bundled skill on first run and kept across updates). Structured backend and app logs go to `~/.multiverse/logs/backend.log` (rotated at about 5 MB, with one previous file kept). UI errors include a request ID that can be matched to the backend log. Request bodies are not logged, and common GitHub token formats are redacted. Help → Show Logs (⇧⌘L) opens the log in Console; Reveal Logs in Finder shows the file. To update, replace the app; to uninstall, delete it and optionally `~/.multiverse`.

## Run from source

```bash
npm install
npm start            # backend only, http://127.0.0.1:4317
cd mac && ./make-app.sh && open Multiverse.app   # dev app; finds the backend by walking up, or via PR_REVIEW_HOME
npm test && npm run typecheck
```

## Updates

The app checks its GitHub releases every few hours (through `gh`, since the repo is private), downloads the new DMG in the background and shows "Update to X" in the sidebar footer; clicking it swaps the installed app and restarts. Settings > About & updates shows the installed version and turns this off. Only apps in `/Applications` update themselves.

## Releases and versioning

`VERSION` is the single source of truth (semver). `make-app.sh` writes it to `CFBundleShortVersionString` and the commit count to `CFBundleVersion`; keep `package.json` `version` equal to it. See `CHANGELOG.md`.

Rules: everything before the first published release was 1.0.0. From then on every change that ships bumps the version: **patch** (1.0.x) for bug fixes, **minor** (1.x.0) for new features, **major** (x.0.0) for breaking changes. Never replace a published DMG; publish a new version instead.

```bash
# 1. bump VERSION and package.json, add a CHANGELOG entry, commit
npm run package          # typecheck, tests, self-contained app, dist/Multiverse-<version>.dmg + .sha256
./scripts/release.sh --tag   # same, plus the git tag v<version> (clean tree required)
git push --follow-tags
```

Pushing a `v*` tag makes the GitHub Actions workflow build the DMG and attach it to a GitHub Release. Rollback: install a previous DMG, or `git checkout v<old>` and rebuild.

Needs Node 20+, `gh` logged in to your GitHub host (with `read:org` for team requests), `jq`, and a Copilot login. The SDK uses its own bundled runtime.

| Env var | Default | Meaning |
|---|---|---|
| `ALLOW_POSTING` | on | Posting is on by default. Set to `0` to start in dry-run mode, where submit only shows the payload (also togglable in Settings → Posting). |
| `GH_HOST` | first host `gh` is signed in to | GitHub host (also selectable in Settings → Account) |
| `REVIEW_MODEL` | `auto` | Copilot model |
| `PORT`, `POLL_MS` | `4317`, `120000` | Server port, pending-PR refresh interval |
| `PR_REVIEW_DATA` | `~/.multiverse` | Drafts and session workdirs |
| `SKILL_DIR` | `./skill` (packaged app: `~/.multiverse/skill`) | Where the rules markdown lives |
| `PR_REVIEW_USE_ENV_CLI` | unset | Set to `1` to honour `COPILOT_CLI_PATH`; by default it is ignored because an old CLI breaks the SDK handshake |

## How it works

- `skill/` is an independent copy of the `code-review` skill. The app builds the model's system prompt from its Review Philosophy (`SKILL.md`), `references/review-rules.md`, and `references/comment-style.md`; editing them in the Rules tab affects the next review. The other skill files (`draft-format.md`, `re-review.md`, `finding-prs.md`) describe the CLI workflow and are not used in the prompt, except `scripts/pending-reviews.sh`, which lists pending PRs.
- Deterministic work (PR list, diff, threads, CI, posting) never goes through the model. The model returns structured JSON (zod schema); comments pointing to lines outside the diff are flagged and sent in the review body instead of inline.
- One Copilot session per PR draft, so follow-up questions keep context; sessions resume after a restart. The model can only read files at the PR head (`get_file` tool); shell and edit tools are disabled.
- Posting re-checks the head SHA and sends one review with all accepted comments, as the skill does.
- The server listens on 127.0.0.1 only and rejects foreign `Host`/`Origin` headers.

## Tests

```bash
npm run test:all     # typecheck + backend + Swift
npm test             # backend only (node:test)
npm run test:swift   # SwiftUI app logic (swift-testing, ./mac/test.sh)
npm run test:smoke   # launches the packaged app (posting off, temp data) and checks backend + window; closes any running Multiverse
```

Nothing touches GitHub or your data: backend tests run against a temporary data dir and a fake `gh` on the PATH (`test/helpers.ts`), and `server.test.ts` starts the real HTTP server on a free port. Swift tests cover the diff parser, split pairing, models and JSON decoding, syntax highlighting and the sidebar logic of the store. `mac/test.sh` also works with only the Command Line Tools (no Xcode). The smoke test needs `./mac/make-app.sh` first and an unlocked screen. The SwiftUI views themselves are not tested in detail.

## Layout

`src/` core (gh, prs, diff, rules, prompt, drafts, ai, submit, service, server), `mac/` SwiftUI app, `test/` unit tests, `PLAN.md` design.

## Native macOS app (SwiftUI, dark)

`mac/` is a SwiftUI app (no Xcode needed, only Command Line Tools). It starts the Node backend itself and stops it on quit.

- Sidebar with live pending PRs grouped by repeated ticket key or repository (multi-select, per-PR status: reviewing / queued / review ready / outdated). Ticket groups can be reviewed with the other PR diffs as shared AI context.
- Review one, the selected, those without a review, or all (up to "Parallel reviews" at a time, set in Settings). You can keep working on another PR meanwhile.
- Write your own comments: "Add comment" in the Review tab, or hover a diff line and click +. They can cover a block of lines (drag over the line numbers in the diff, or fill "To line"). "Check with AI" reads the code and tells you whether what you wrote holds up (backed, partly right, or not supported); "Rewrite with AI" proposes a rewrite following your rules and style (and maybe code) that you accept with "Use this" or reject with "Keep mine". They are accepted by default, validated against the diff, and kept when the AI review is re-run.
- Review / Walkthrough / Diff / Ask AI / Timeline as flat underlined tabs under the PR header, with count badges. Review is the default. A **Submit review** bar at the bottom of every tab shows the accepted-comments counter, "Accept all" and opens the Submit sheet (verdict, message, threads to resolve).
- **Walkthrough**: on demand, the AI explains the change step by step (cached per commit) so you review the feature and not just the diff. Every claim cites a file, lines and a verbatim quote that the backend checks against the real code; claims it cannot prove are dropped and doubts become questions under "What to check". Files no step covers are listed. Per step: Looks good, I have a doubt or Problem; the last two open a form (with Check and Rewrite with AI) that adds a comment on the cited code to Review (doubt = optional, problem = blocker). "Clear" resets your decisions; Submit opens on Request changes when you have accepted blockers.
- **Timeline**: what happened to the PR by day, with filters for "Since my last review" (off by default), commits, reviews, comments and bots. Discard an AI review; "Accept all" comments; existing GitHub threads show in the diff.
- Sidebar: "Needs me" vs "All involved" scopes, search, filters (hide drafts, unreviewed, author) and sort (repo / latest commit / title).
- Diff: files grouped by folder, per-file "Viewed" (persisted per head commit) with progress, syntax highlighting, Find in file, Expand all context.
- Proposed comments in the Diff can be accepted or dropped in place (with Undo). The toolbar Refresh shows progress while checking for new PRs.
- Review tab: filter by severity/status, group by file.
- Account: avatar and popover top-right; Settings (native Form) → Account shows Copilot/gh login state and how to sign in.
- Notification when a background review finishes (if the app is inactive or the PR isn't selected).
- "Later" menu (PR header and right-click in the sidebar): mark a PR as seen or snooze it (1 hour, tomorrow, a week). It returns to Needs attention when it changes (new commits or a new author reply) or the snooze ends. Seen/snoozed state survives restarts.
- Menu bar item with the number of PRs needing attention and the first ten (Settings → turn it off).
- Split diff: drag over a half's line numbers to comment a block, like in unified mode.
- Shortcuts: ⌘R refresh, ⌘↩ run review, ⌘1–5 tab (Review, Walkthrough, Diff, Ask AI, Timeline), ⌘, Settings, ⌘K quick open, ⌘[ / ⌘] prev/next PR, ⌘⇧A accept all, ⌘F find in file, ⌥↑/⌥↓ prev/next file, j/k move, v toggle viewed.
- A dev build must stay inside this project (it locates the backend by walking up) or use `PR_REVIEW_HOME`; the release build embeds the backend.
- Posting is on by default; set `ALLOW_POSTING=0` (or turn it off in Settings → Posting) for a dry run.

### Settings (⌘,)

Structured, auto-saved, no raw Markdown: ignored repos/authors and refresh interval; global and per-repository ticket title regexes; review rules (toggle, edit, add, delete per rule or area, stored in `skill/references/review-rules.md`, switched-off rules are written as `- [ ] ...` and never sent to the model); strictness, tone, length, language, max comments and your own instructions; AI model (one for reviews and a cheaper, faster "writing tools" model for Check, Rewrite and thread replies, with a $ to $$$$ price tier per model); and whether posting is allowed. Stored in `~/.multiverse/settings.json`.

**Host, sources and profiles.** Nothing is tied to one company or account:
- *Account*: pick the GitHub host (automatic, any host `gh` is signed in to, or custom). A warning shows when Copilot is signed in to a different host.
- *PR sources*: which PRs count as waiting for you (review requested, my teams, assignee, reviewed before), drafts, hide-if-already-reviewed, organizations, extra GitHub search qualifiers, result limit and a Test button.
- *Profiles*: per-repository glob (e.g. `acme/api-*`) overrides of strictness, tone, length, language, max comments, suggestion blocks, model and writing model, extra instructions, and optionally their own review rules (picked in the Review rules scope menu).
- *Import / Export*: XML with settings, sources, profiles and rules. The host and the posting permission are never exported or imported.
- The skill texts use `{{host}}` and `{{user}}` placeholders, filled in when prompts are built.

### PR cards, multi-host and submit safety
- PR cards show size (+/−, files), CI state and approvals. Sort by Priority, Waiting longest or Smallest diff.
- Settings → Account → "More hosts" searches several GitHub hosts at once (each needs `gh auth login`). PRs carry their host; drafts on extra hosts are keyed `host/owner/repo#n`.
- Accepted comments become **Posted** after a real submit and are never sent twice. The sidebar shows "N to submit" / "Submitted".
- The Submit sheet warns before posting (approve with blockers, request changes without blockers, undecided comments, stale draft).
- Click a comment's `path:line` to jump to and highlight the diff line; "Show in review" in the diff jumps back.
- Approve or comment without an AI review: the **Approve** button in the PR header, or the Submit sheet, which works without a draft. Once you submit for real, the PR leaves "Needs attention" until new commits arrive or the author answers you again.
- **Threads** (Review tab): only threads you started are listed; a switch adds other reviewers' threads, marked "Started by X". Open threads with replies since your last comment are highlighted and sorted first. The AI drafts an answer to each new reply automatically (it also says whether to close the thread); send it, send & resolve, edit it, write your own, or just resolve. Resolved threads can be reopened. Posting honours dry run.
- **Author replied**: a PR also needs your attention when its author has dealt with **all** your open review threads (answered each one or resolved it) and you have not replied or submitted a review since. One thread still unanswered keeps the badge away, even without new commits. It shows an "Author replied" badge and notifies once per new reply. Needs "PRs I reviewed before" enabled in PR sources.
- "Ready to merge" chip: approved, checks passing and no conflicts (GitHub `mergeStateStatus` is `CLEAN`). Conflicts and "behind base" are flagged too.
- Single-key shortcuts (ignored while typing): `n`/`p` next/previous PR, `1`–`5` tabs, `/` quick open, `⇧A` approve, `?` help. In Review: `j`/`k` move between comments, `a` accept, `d` drop, `o` open in the diff.
- Diff: unified or side-by-side layout (toggle in the file header) and a minimap with changes, comments and the visible area; click it to jump.
- Alerts (Settings → Pull requests): red count on the Dock icon and a notification when a new PR needs your attention. macOS must allow notifications and "Badge app icon" for Multiverse.
- Safety and feedback: real review submits (not approvals) wait a few seconds with an **Undo** (⌘Z; Settings → Posting, 0–10 s), posting is on by default (a banner shows only in dry-run mode, which Settings → Posting turns on for testing), and reviews show progress (step, files read, elapsed) with **Cancel**.
- The sidebar remembers filters, sort, tab and selection; groups by Priority ("Ready to approve" for green, mergeable PRs you have not approved, then "Requested of you", "Author replied", …); has compact rows and an "Updated … ago" footer. Errors offer "Try again".
- Diff: changed words are highlighted inside modified lines, the file filter also searches code, `u` jumps to the next unviewed file and "Hide viewed" tidies the list. Drag-to-comment works in unified layout only.
- Settings have a search box; a welcome sheet appears on first launch; animations respect macOS Reduce Motion.

## License

Proprietary, all rights reserved (see `LICENSE`). Private repository.
