import { test } from "node:test";
import assert from "node:assert/strict";
import { indexDiff, isLineInDiff, fileDiff } from "../src/diff.js";
import { toDraft, patchComment, emptyDraft, addManualComment, deleteManualComment } from "../src/drafts.js";
import { buildPayload } from "../src/submit.js";
import { DraftSchema } from "../src/prompt.js";

const DIFF = `diff --git a/src/a.py b/src/a.py
index 111..222 100644
--- a/src/a.py
+++ b/src/a.py
@@ -10,4 +10,5 @@ def f():
 ctx1
-old
+new1
+new2
 ctx2
diff --git a/old.txt b/old.txt
deleted file mode 100644
--- a/old.txt
+++ /dev/null
@@ -1,2 +0,0 @@
-gone1
-gone2
diff --git a/new file.ts b/new file.ts
new file mode 100644
--- /dev/null
+++ b/new file.ts
@@ -0,0 +1,2 @@
+a
+b
`;

test("indexDiff maps added, removed and context lines", () => {
  const idx = indexDiff(DIFF);
  assert.ok(isLineInDiff(idx, "src/a.py", 10));
  assert.ok(isLineInDiff(idx, "src/a.py", 11));
  assert.ok(isLineInDiff(idx, "src/a.py", 12));
  assert.ok(isLineInDiff(idx, "src/a.py", 13));
  assert.ok(!isLineInDiff(idx, "src/a.py", 14));
  assert.ok(isLineInDiff(idx, "src/a.py", 11, "LEFT"));
  assert.ok(!isLineInDiff(idx, "src/a.py", 13, "LEFT"));
  assert.ok(isLineInDiff(idx, "new file.ts", 2));
  assert.ok(!isLineInDiff(idx, "missing.ts", 1));
});

const out = DraftSchema.parse({
  comments: [
    { title: "ok", path: "src/a.py", line: 11, side: "RIGHT", startLine: null, severity: "blocker", body: "Body one", suggestion: "fixed" },
    { title: "bad line", path: "src/a.py", line: 99, side: "RIGHT", startLine: null, suggestion: null, severity: "optional", body: "Outside" },
    { title: "range", path: "src/a.py", startLine: 11, line: 12, side: "RIGHT", suggestion: null, severity: "optional", body: "Range" },
  ],
  considered: 5, dropped: 2, skimmed: [], summary: "s", recommendation: "comment",
  reviewMessage: "Please resolve the outstanding review blockers.",
});

test("toDraft flags comments whose line is not in the diff", () => {
  const d = toDraft("o/r#1", "abc", "sess", out, DIFF);
  assert.equal(d.comments[0].invalid, undefined);
  assert.match(d.comments[1].invalid!, /not part of the PR diff/);
  assert.equal(d.comments[2].invalid, undefined);
  assert.equal(d.comments[0].side, "RIGHT");
});

test("patchComment marks edits and changes status", () => {
  const d = toDraft("o/r#1", "abc", "sess", out, DIFF);
  const id = d.comments[0].id;
  patchComment(d, id, { status: "accepted" });
  assert.equal(d.comments[0].edited, false);
  patchComment(d, id, { body: "New text" });
  assert.equal(d.comments[0].edited, true);
  assert.throws(() => patchComment(d, "nope", {}));
});

test("buildPayload sends only accepted comments, invalid ones go to the body", () => {
  const d = toDraft("o/r#1", "abc", "sess", out, DIFF);
  d.comments.forEach((c) => (c.status = "accepted"));
  d.comments[2].status = "dropped";
  const p = buildPayload(d, { event: "COMMENT", body: "Hi" });
  assert.equal(p.commit_id, "abc");
  assert.equal(p.comments.length, 1);
  assert.match(p.comments[0].body, /```suggestion\nfixed\n```/);
  assert.match(p.body, /^Hi\n\n`src\/a.py:99` - Outside/);
});

test("buildPayload uses start_line for ranges and requires content for REQUEST_CHANGES", () => {
  const d = toDraft("o/r#1", "abc", "sess", out, DIFF);
  d.comments[2].status = "accepted";
  const p = buildPayload(d, { event: "REQUEST_CHANGES" });
  assert.deepEqual([p.comments[0].start_line, p.comments[0].line], [11, 12]);
  assert.ok(p.body.length > 0);
  d.comments[2].status = "pending";
  assert.throws(() => buildPayload(d, { event: "REQUEST_CHANGES" }), /needs a body/);
});

import { filterIgnored, normalize, preferencesPrompt, sanitize, ticketKeyFor } from "../src/settings.js";
import { parseRules, serializeRules, stripDisabled } from "../src/rules.js";
import { readFileSync } from "node:fs";

test("ignored repos and authors are normalized and filtered case-insensitively", () => {
  assert.deepEqual(normalize([" CDH/Foo ", "cdh/foo", "bad", 3]), ["cdh/foo"]);
  const prs = [{ repo: "CDH/Foo", author: "a" }, { repo: "CDH/Bar", author: "Bot" }, { repo: "CDH/Baz", author: "c" }];
  assert.deepEqual(filterIgnored(prs, { ignoredRepos: ["cdh/foo"], ignoredAuthors: ["bot"] }).map((p) => p.repo), ["CDH/Baz"]);
});

test("settings are validated and clamped", () => {
  const s = sanitize({ pollSeconds: 5, tone: "rude", maxComments: 999, instructions: [{ text: " x " }, { text: "" }] });
  assert.equal(s.pollSeconds, 30);
  assert.equal(s.tone, "friendly");
  assert.equal(s.maxComments, 50);
  assert.deepEqual(s.instructions.map((i) => [i.text, i.enabled]), [["x", true]]);
  assert.match(preferencesPrompt({ ...s, language: "Portuguese", maxComments: 3 }), /Portuguese[\s\S]*at most 3/);
});

test("ticket keys use a repository override before the global regex", () => {
  const settings = sanitize({
    ticketRegex: String.raw`\b[A-Z][A-Z0-9]+-\d+\b`,
    ticketRegexByRepo: { "Acme/Shop": String.raw`TASK-\d+`, bad: "[" },
  });
  assert.equal(ticketKeyFor({ repo: "acme/shop", title: "TASK-42: Update checkout" }, settings), "TASK-42");
  assert.equal(ticketKeyFor({ repo: "acme/api", title: "Fix CDHX-12345 handling" }, settings), "CDHX-12345");
  assert.equal(ticketKeyFor({ repo: "acme/shop", title: "CDHX-12345: Update checkout" }, settings), undefined);
  assert.equal(sanitize({ ticketRegex: "[" }).ticketRegex, sanitize({}).ticketRegex);
});

test("rules round-trip through the structured editor and disabled rules are stripped", () => {
  const md = readFileSync(new URL("../skill/references/review-rules.md", import.meta.url), "utf8");
  const sections = parseRules(md);
  assert.ok(sections.some((s) => s.kind === "skip" && s.items.length > 5));
  assert.deepEqual(parseRules(serializeRules(sections)), sections);
  sections[0].items[0].enabled = false;
  const out = serializeRules(sections);
  assert.match(out, /^- \[ \] /m);
  assert.ok(!/^- \[ \]/m.test(stripDisabled(out)));
});

test("manual comments are accepted, validated against the diff, and only they can be deleted", () => {
  const d = emptyDraft("o/r#1", "abc");
  const ok = addManualComment(d, { path: "src/a.py", line: 11, body: "Why not reuse f()?\nMore" }, DIFF);
  assert.equal(ok.status, "accepted");
  assert.equal(ok.title, "Why not reuse f()?");
  assert.equal(ok.invalid, undefined);
  const bad = addManualComment(d, { path: "src/a.py", line: 99, body: "x" }, DIFF);
  assert.match(bad.invalid ?? "", /not part of the PR diff/);
  assert.throws(() => addManualComment(d, { path: "src/a.py", line: 11, body: "  " }, DIFF), /required/);
  const old = addManualComment(d, { path: "src/a.py", line: 12, side: "LEFT", body: "why removed?", suggestion: "x" }, DIFF);
  assert.equal(old.suggestion, undefined);
  d.comments.pop();
  deleteManualComment(d, ok.id);
  assert.equal(d.comments.length, 1);
  d.comments[0].manual = false;
  assert.throws(() => deleteManualComment(d, d.comments[0].id), /Only your own/);
});

test("manual comments can span a range, and fileDiff isolates one file", () => {
  const d = emptyDraft("o/r#1", "abc");
  const r = addManualComment(d, { path: "src/a.py", startLine: 11, line: 12, body: "x" }, DIFF);
  assert.equal(r.startLine, 11);
  assert.equal(r.invalid, undefined);
  assert.equal(addManualComment(d, { path: "src/a.py", startLine: 12, line: 12, body: "x" }, DIFF).startLine, undefined);
  assert.throws(() => addManualComment(d, { path: "src/a.py", startLine: 13, line: 12, body: "x" }, DIFF), /first line/);
  const f = fileDiff(DIFF, "src/a.py");
  assert.match(f, /\+new1/);
  assert.ok(!f.includes("old.txt"));
  assert.equal(fileDiff(DIFF, "missing.ts"), "");
});

test("profileFor picks the first matching glob and effectiveSettings overrides only what is set", async () => {
  const { profileFor, effectiveSettings, sanitize } = await import("../src/settings.js");
  const s = sanitize({
    tone: "friendly",
    profiles: [
      { id: "a", name: "A", patterns: ["acme/api-*"], style: { tone: "direct" }, instructions: [{ id: "1", text: "x", enabled: true }] },
      { id: "b", name: "B", patterns: ["acme/*"], style: { maxComments: 2 } },
    ],
  });
  assert.equal(profileFor("acme/api-core", s)?.id, "a");
  assert.equal(profileFor("acme/web", s)?.id, "b");
  assert.equal(profileFor("other/web", s), undefined);
  const e = effectiveSettings("acme/api-core", s);
  assert.equal(e.tone, "direct");
  assert.equal(e.length, s.length);
  assert.ok(e.instructions.some((i) => i.text === "x"));
  assert.equal(effectiveSettings("other/web", s).tone, "friendly");
});

test("evaluatePr honours the configured sources", async () => {
  const { evaluatePr } = await import("../src/prs.js");
  const { DEFAULT_SOURCES } = await import("../src/settings.js");
  const node = (o: any = {}) => ({
    number: 1, title: "t", url: "u", isDraft: false, headRefOid: "h", author: { login: "bob" },
    commits: { nodes: [{ commit: { committedDate: "2024-01-01" } }] }, assignees: { nodes: [] },
    reviewRequests: { nodes: [{ requestedReviewer: { __typename: "User", login: "me" } }] },
    reviews: { nodes: [] }, comments: { nodes: [] }, ...o,
  });
  const ctx = { repo: "a/b", me: "me", teams: [], sources: DEFAULT_SOURCES };
  assert.ok(evaluatePr(node(), ctx));
  assert.equal(evaluatePr(node(), { ...ctx, sources: { ...DEFAULT_SOURCES, reviewRequested: false } }), null);
  assert.equal(evaluatePr(node({ isDraft: true }), { ...ctx, sources: { ...DEFAULT_SOURCES, includeDrafts: false } }), null);
  assert.equal(evaluatePr(node({ reviews: { nodes: [{ author: { login: "me" }, state: "COMMENTED", commit: { oid: "h" } }] } }), ctx), null);
});

test("an author reply to my comment brings the PR back until I answer", async () => {
  const { evaluatePr } = await import("../src/prs.js");
  const { DEFAULT_SOURCES } = await import("../src/settings.js");
  const thread = (comments: any[], resolvedBy?: string) => ({ reviewThreads: { nodes: [{ isResolved: !!resolvedBy, resolvedBy: resolvedBy ? { login: resolvedBy } : null, comments: { nodes: comments } }] } });
  const c = (who: string, at: string) => ({ author: { login: who }, createdAt: at });
  const node = (o: any = {}) => ({
    number: 1, title: "t", url: "u", isDraft: false, headRefOid: "h", author: { login: "bob" },
    commits: { nodes: [{ commit: { committedDate: "2024-01-01" } }] }, assignees: { nodes: [] }, reviewRequests: { nodes: [] },
    reviews: { nodes: [{ author: { login: "me" }, state: "COMMENTED", commit: { oid: "h" } }] }, comments: { nodes: [] }, ...o,
  });
  const ctx = { repo: "a/b", me: "me", teams: [], sources: DEFAULT_SOURCES };
  assert.equal(evaluatePr(node(thread([c("me", "2024-01-02"), c("bob", "2024-01-03")])), ctx)?.authorRepliedAt, "2024-01-03");
  assert.equal(evaluatePr(node(thread([c("me", "2024-01-02"), c("bob", "2024-01-03"), c("me", "2024-01-04")])), ctx), null);
  assert.equal(evaluatePr(node(thread([c("me", "2024-01-02"), c("bob", "2024-01-03")], "me")), ctx), null);
  assert.ok(evaluatePr(node(thread([c("me", "2024-01-02"), c("bob", "2024-01-03")], "bob")), ctx));
  const two = (a: any[], b: any[]) => ({ reviewThreads: { nodes: [{ isResolved: false, comments: { nodes: a } }, { isResolved: false, comments: { nodes: b } }] } });
  assert.equal(evaluatePr(node(two([c("me", "2024-01-02"), c("bob", "2024-01-03")], [c("me", "2024-01-02")])), ctx), null);
  assert.equal(evaluatePr(node(two([c("me", "2024-01-02"), c("bob", "2024-01-03")], [c("me", "2024-01-02"), c("bob", "2024-01-04")])), ctx)?.authorRepliedAt, "2024-01-04");
  const approved = { reviews: { nodes: [{ author: { login: "me" }, state: "APPROVED", submittedAt: "2024-01-05", commit: { oid: "h" } }] } };
  assert.equal(evaluatePr(node({ ...thread([c("me", "2024-01-02"), c("bob", "2024-01-03")]), ...approved }), ctx), null);
  assert.equal(evaluatePr(node(thread([c("me", "2024-01-02"), c("carol", "2024-01-03")])), ctx), null);
});

test("posted comments are frozen and never sent again", () => {
  const d = toDraft("o/r#1", "abc", "sess", out, DIFF);
  d.comments.forEach((c) => (c.status = "accepted"));
  d.comments[0].status = "posted";
  assert.throws(() => patchComment(d, d.comments[0].id, { body: "x" }));
  assert.throws(() => patchComment(d, d.comments[1].id, { status: "posted" }));
  const p = buildPayload(d, { event: "COMMENT", body: "" });
  assert.ok(p.comments.every((c) => !c.body.includes(d.comments[0].body)));
});

test("prKey only prefixes hosts other than the main one", async () => {
  const { prKey } = await import("../src/prs.js");
  const { config } = await import("../src/config.js");
  assert.equal(prKey({ owner: "o", repo: "r", number: 1 } as any), "o/r#1");
  assert.equal(prKey({ owner: "o", repo: "r", number: 1, host: config.host } as any), "o/r#1");
  assert.equal(prKey({ owner: "o", repo: "r", number: 1, host: "other.example.com" } as any), "other.example.com/o/r#1");
});

test("an empty draft can still be approved", async () => {
  const { emptyDraft } = await import("../src/drafts.js");
  const p = buildPayload(emptyDraft("o/r#9", "abc"), { event: "APPROVE", body: "LGTM" });
  assert.equal(p.event, "APPROVE");
  assert.equal(p.body, "LGTM");
  assert.equal(p.comments.length, 0);
});
