import { test } from "node:test";
import assert from "node:assert/strict";
import { sandbox, DIFF } from "./helpers.js";

await sandbox();
const d = await import("../src/drafts.js");
const { indexDiff, isLineInDiff, fileDiff } = await import("../src/diff.js");

const out = (o: any = {}) => ({
  comments: [{ title: "t", path: "src/a.py", line: 2, startLine: null, side: "RIGHT" as const, severity: "blocker" as const, body: "b", suggestion: null }],
  considered: 2, dropped: 1, skimmed: [], summary: "s", recommendation: "comment" as const,
  reviewMessage: "Please investigate the failing check.", ...o,
});

test("drafts round-trip through disk and keys with odd characters are safe", async () => {
  const key = "ghe.example.com/acme/shop#12";
  const draft = d.toDraft(key, "abc", "s", out(), DIFF);
  assert.equal(draft.reviewMessage, "Please investigate the failing check.");
  await d.saveDraft(draft);
  assert.deepEqual(await d.loadDraft(key), JSON.parse(JSON.stringify(draft)));
  assert.equal(await d.loadDraft("never/saved#1"), null);
});

test("listDrafts summarises drafts and ignores broken files", async () => {
  const { writeFile, mkdir } = await import("node:fs/promises");
  const a = d.toDraft("acme/list#1", "h", "s", out(), DIFF);
  a.comments[0].status = "accepted";
  await d.saveDraft(a);
  await mkdir(`${process.env.PR_REVIEW_DATA}/drafts`, { recursive: true });
  await writeFile(`${process.env.PR_REVIEW_DATA}/drafts/broken.json`, "nope");
  const info = (await d.listDrafts()).find((x) => x.key === "acme/list#1")!;
  assert.deepEqual([info.comments, info.accepted, info.posted], [1, 1, 0]);
});

test("a comment on a line outside the diff is flagged, a range needs both ends in the diff", () => {
  const bad = d.toDraft("k#1", "h", "s", out({ comments: [{ ...out().comments[0], line: 99 }] }), DIFF);
  assert.match(bad.comments[0].invalid!, /not part of the PR diff/);
  const range = d.toDraft("k#1", "h", "s", out({ comments: [{ ...out().comments[0], line: 3, startLine: 50 }] }), DIFF);
  assert.ok(range.comments[0].invalid);
  const ok = d.toDraft("k#1", "h", "s", out({ comments: [{ ...out().comments[0], line: 3, startLine: 2 }] }), DIFF);
  assert.equal(ok.comments[0].invalid, undefined);
});

test("recommendation is preserved when there are no new comments", () => {
  assert.equal(d.toDraft("k#1", "h", "s", out({ comments: [] }), DIFF).recommendation, "comment");
  assert.equal(d.toDraft("k#1", "h", "s", out({ comments: [], recommendation: "request_changes", reviewMessage: null }), DIFF).recommendation, "request_changes");
  assert.equal(d.toDraft("k#1", "h", "s", out({ comments: [], recommendation: "approve", reviewMessage: null }), DIFF).recommendation, "approve");
  assert.equal(d.toDraft("k#1", "h", "s", out(), DIFF).recommendation, "comment");
});

test("dropped AI comments stay suppressed across reruns when line numbers or whitespace change", () => {
  const comment = { ...out().comments[0], title: "Handle missing value", body: "This can crash\nwhen value is missing." };
  const previous = d.toDraft("k#1", "old", "s1", out({ comments: [comment] }), DIFF);
  previous.comments[0].status = "dropped";

  const rerun = d.toDraft("k#1", "new", "s2", out({ comments: [
    { ...comment, line: 3, title: "  HANDLE   MISSING VALUE ", body: "This can crash when value is missing." },
    { ...comment, title: "Different finding", body: "This is a different issue." },
  ] }), DIFF);
  d.suppressDroppedComments(rerun, previous);
  assert.deepEqual(rerun.comments.map((c) => c.title), ["Different finding"]);
  assert.equal(rerun.suppressedComments.length, 1);

  const nextRerun = d.toDraft("k#1", "newer", "s3", out({ comments: [{ ...comment, line: 4 }] }), DIFF);
  d.suppressDroppedComments(nextRerun, rerun);
  assert.equal(nextRerun.comments.length, 0);
  assert.equal(nextRerun.suppressedComments.length, 1);
});

test("patchComment validates ids, edits flag only on real changes, suggestion can be cleared", () => {
  const draft = d.toDraft("k#1", "h", "s", out(), DIFF);
  const id = draft.comments[0].id;
  assert.throws(() => d.patchComment(draft, "nope", {}), /Unknown comment/);
  assert.equal(d.patchComment(draft, id, { body: "b" }).edited, false);
  assert.equal(d.patchComment(draft, id, { status: "accepted" }).status, "accepted");
  assert.equal(d.patchComment(draft, id, { suggestion: "x" }).suggestion, "x");
  assert.equal(d.patchComment(draft, id, { suggestion: "" }).suggestion, undefined);
  assert.equal(draft.comments[0].edited, true);
  assert.equal(d.patchComment(draft, id, { severity: "optional" }).severity, "optional");
});

test("manual comments: unknown file is rejected as not in the diff", () => {
  const draft = d.emptyDraft("k#2", "h");
  const c = d.addManualComment(draft, { path: "nope.ts", line: 1, side: "RIGHT", body: "x" } as any, DIFF);
  assert.ok(c.invalid);
  assert.equal(c.manual, true);
  assert.equal(draft.comments.length, 1);
  assert.throws(() => d.deleteManualComment(draft, "missing"), /Unknown comment/);
});

test("manual PR-wide comments need no file or line and are accepted", () => {
  const draft = d.emptyDraft("k#3", "h");
  const c = d.addManualComment(draft, { scope: "general", body: "Overall, this looks good." }, DIFF);
  assert.equal(c.scope, "general");
  assert.equal(c.body, "Overall, this looks good.");
  assert.equal(c.status, "accepted");
  assert.equal(c.invalid, undefined);
});

test("discardAiReview keeps manual comments only and deletes empty drafts", async () => {
  const draft = d.toDraft("acme/discard#1", "h", "sess", out(), DIFF);
  d.addManualComment(draft, { path: "src/a.py", line: 2, side: "RIGHT", body: "mine" } as any, DIFF);
  await d.saveDraft(draft);
  const kept = await d.discardAiReview("acme/discard#1");
  assert.equal(kept?.sessionId, "");
  assert.deepEqual(kept?.comments.map((c) => c.body), ["mine"]);
  assert.equal(kept?.summary, "");
  assert.equal(kept?.reviewMessage, undefined);
  const only = d.toDraft("acme/discard#2", "h", "sess", out(), DIFF);
  await d.saveDraft(only);
  assert.equal(await d.discardAiReview("acme/discard#2"), null);
  assert.equal(await d.loadDraft("acme/discard#2"), null);
  assert.equal(await d.discardAiReview("acme/never#3"), null);
});

test("indexDiff: no-newline marker does not shift numbers, binary and empty diffs are fine", () => {
  const diff = `diff --git a/f.txt b/f.txt
--- a/f.txt
+++ b/f.txt
@@ -1,2 +1,2 @@
-a
\\ No newline at end of file
+b
\\ No newline at end of file
 c
diff --git a/img.png b/img.png
Binary files a/img.png and b/img.png differ
`;
  const idx = indexDiff(diff);
  assert.deepEqual([...idx.get("f.txt")!.RIGHT], [1, 2]);
  assert.deepEqual([...idx.get("f.txt")!.LEFT], [1, 2]);
  assert.equal(idx.has("img.png"), false);
  assert.equal(indexDiff("").size, 0);
});

test("indexDiff: several hunks, and lines starting with '++' or '--' inside a hunk are content", () => {
  const diff = `diff --git a/f.js b/f.js
--- a/f.js
+++ b/f.js
@@ -1,2 +1,2 @@
 keep
---old comment
+++new comment
@@ -40 +40,2 @@
 x
+y
`;
  const idx = indexDiff(diff).get("f.js")!;
  assert.ok(idx.LEFT.has(2) && idx.RIGHT.has(2));
  assert.ok(idx.RIGHT.has(40) && idx.RIGHT.has(41));
  assert.ok(!idx.RIGHT.has(42) && !idx.LEFT.has(41));
});

test("isLineInDiff defaults to the right side and handles unknown files", () => {
  const idx = indexDiff(DIFF);
  assert.equal(isLineInDiff(idx, "src/a.py", 2), true);
  assert.equal(isLineInDiff(idx, "src/a.py", 2, "LEFT"), true);
  assert.equal(isLineInDiff(idx, "src/a.py", 3, "LEFT"), true);
  assert.equal(isLineInDiff(idx, "src/a.py", 4, "LEFT"), false);
  assert.equal(isLineInDiff(idx, "src/a.py", 5), false);
  assert.equal(isLineInDiff(idx, "other.py", 1), false);
});

test("fileDiff treats regex characters in the path literally", () => {
  const diff = `diff --git a/a+b.ts b/a+b.ts\n--- a/a+b.ts\n+++ b/a+b.ts\n@@ -1 +1 @@\n-x\n+y\ndiff --git a/aab.ts b/aab.ts\n--- a/aab.ts\n+++ b/aab.ts\n@@ -1 +1 @@\n-1\n+2\n`;
  assert.match(fileDiff(diff, "a+b.ts"), /\+y/);
  assert.ok(!fileDiff(diff, "a+b.ts").includes("aab"));
});

test("withDraftLock runs work on one draft one after another, even when an earlier job fails", async () => {
  const order: string[] = [];
  const slow = d.withDraftLock("acme/lock#1", async () => { await new Promise((r) => setTimeout(r, 30)); order.push("slow"); });
  const boom = d.withDraftLock("acme/lock#1", async () => { order.push("boom"); throw new Error("x"); });
  const last = d.withDraftLock("acme/lock#1", async () => { order.push("last"); return 7; });
  await assert.rejects(boom);
  assert.equal(await last, 7);
  await slow;
  assert.deepEqual(order, ["slow", "boom", "last"]);
});

test("concurrent saves of one draft never corrupt the file", async () => {
  const draft = d.toDraft("acme/race#1", "h", "s", out(), DIFF);
  await Promise.all(Array.from({ length: 20 }, (_, i) => d.saveDraft({ ...draft, summary: `s${i}` })));
  const back = await d.loadDraft("acme/race#1");
  assert.match(back!.summary, /^s\d+$/);
});

test("patchComment rejects an unknown status or severity", () => {
  const draft = d.toDraft("acme/p#1", "h", "s", out(), DIFF);
  const id = draft.comments[0].id;
  assert.throws(() => d.patchComment(draft, id, { status: "weird" as any }), /Bad status/);
  assert.throws(() => d.patchComment(draft, id, { severity: "huge" as any }), /Bad severity/);
  assert.equal(draft.comments[0].status, "pending");
});
