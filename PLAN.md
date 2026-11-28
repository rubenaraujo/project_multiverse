# Plan

## Verified (spike)
- `@github/copilot-sdk` 1.0.34 works on this machine with the user's existing Copilot login; it ships its own runtime (`@github/copilot-sdk-darwin-arm64`). `COPILOT_CLI_PATH` in the environment must be unset, otherwise an old CLI causes a protocol version mismatch.
- The SDK supports: per-session system message, custom tools (`defineTool`), tool allow/deny lists (`availableTools`/`excludedTools`), streaming events, resume by session id.
- `gh` is authenticated on github.com and bmw.ghe.com. Node 24.

## Architecture
Local Node/TypeScript service with a minimal web UI. The UI is deliberately thin so it can later be wrapped in a native macOS shell (WKWebView/Tauri) without touching the core.

```
src/
  config.ts      paths (skill dir, data dir), host
  gh.ts          run gh with GH_HOST, graphql helper
  prs.ts         pending PRs (skill/scripts/pending-reviews.sh), PR details, diff, threads
  diff.ts        parse unified diff -> valid (path, line, side) set
  rules.ts       read/write skill markdown (whitelisted files)
  prompt.ts      build system prompt from skill markdown (philosophy, rules, comment style)
  ai.ts          Copilot SDK: one session per PR+head; generateDraft -> JSON; ask follow-ups
  drafts.ts      draft store (JSON on disk): comments with status pending/accepted/dropped/edited
  submit.ts      head-SHA check, diff-line validation, POST single review, resolve threads
  server.ts      HTTP API + SSE for live updates + static UI
  poller.ts      periodic pending-PR refresh, emits changes
mac/             native SwiftUI app (the web UI was removed)
test/            unit tests (diff, drafts, prompt, submit payload, JSON parsing)
```

## Rules of the design
- Deterministic work (PR list, diff, threads, posting) never goes through the model.
- The model only returns structured comments (`title, path, line, startLine?, side, severity, body, suggestion?`), validated with zod; comments pointing to lines outside the diff are rejected/flagged before the user sees them.
- Nothing is posted without an explicit user action in the UI; the head SHA is re-checked before posting (same as the skill).
- The model gets read-only context: PR metadata, existing threads, diff, and a `get_file(path, ref)` tool backed by `gh api`. All built-in tools (shell, edit) are excluded.
- Follow-up questions use the same session, with the targeted comment included as context.
- Rules and comment style live in `skill/*.md`; the UI edits those files, and the prompt is rebuilt on every new draft.

## API
- `GET /api/prs` (+ `GET /api/events` SSE for changes)
- `GET /api/pr/:owner/:repo/:n` details, diff, threads
- `POST /api/pr/:owner/:repo/:n/review` generate draft (streams progress)
- `PATCH /api/pr/.../comments/:id` accept / drop / edit
- `POST /api/pr/.../ask` follow-up question (optionally about a comment)
- `POST /api/pr/.../submit` {event, commentIds, resolveThreadIds}
- `GET/PUT /api/rules/:name`

## Steps
1. Scaffold + core modules (gh, prs, diff) with tests.
2. rules + prompt + drafts.
3. ai.ts with SDK; test JSON output and tool restriction against a real PR.
4. submit.ts with dry-run mode (default) so posting can be tested without writing to a PR.
5. server + poller + minimal UI.
6. End-to-end check on a real pending PR (read-only; submit in dry-run).

## Out of scope for now
Native packaging, polished UI, notifications, multi-user.
