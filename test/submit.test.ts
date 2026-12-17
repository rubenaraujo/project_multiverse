import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { sandbox, json } from "./helpers.js";

const sb = await sandbox();
const { submit, commentText } = await import("../src/submit.js");
const { saveSettings } = await import("../src/settings.js");
const { emptyDraft, loadDraft, saveDraft } = await import("../src/drafts.js");
type Draft = Awaited<ReturnType<typeof emptyDraft>>;

const pr = { owner: "acme", repo: "shop", number: 7 };
const KEY = "acme/shop#7";

function draft(): Draft {
  const d = emptyDraft(KEY, "abc1234def");
  d.sessionId = "s1";
  d.comments.push(
    { id: "c1", title: "t", path: "a.ts", line: 3, side: "RIGHT", severity: "blocker", body: "fix", status: "accepted", edited: false },
    { id: "c2", title: "t", path: "a.ts", line: 9, side: "RIGHT", severity: "optional", body: "nit", status: "pending", edited: false },
  );
  return d;
}

beforeEach(async () => {
  await saveSettings({ allowPosting: true });
  await sb.routes([
    { match: "headRefOid", stdout: "abc1234def\n" },
    { match: "api graphql", stdout: json({ data: {} }) },
    { match: "--method POST", stdout: "{}" },
  ]);
});

test("commentText appends a suggestion block", () => {
  const [c] = draft().comments;
  assert.equal(commentText(c), "fix");
  assert.equal(commentText({ ...c, suggestion: "x = 1" }), "fix\n\n```suggestion\nx = 1\n```");
});

test("dry run builds the payload and calls nothing", async () => {
  const d = draft();
  d.reviewMessage = "Please resolve the blocker.";
  const r = await submit(pr, d, { event: "COMMENT", dryRun: true });
  assert.equal(r.dryRun, true);
  assert.equal(r.payload.comments.length, 1);
  assert.equal(d.reviewMessage, "Please resolve the blocker.");
  assert.deepEqual(await sb.calls(), []);
});

test("posting disabled in settings means dry run by default", async () => {
  await saveSettings({ allowPosting: false });
  const r = await submit(pr, draft(), { event: "APPROVE" });
  assert.equal(r.dryRun, true);
  assert.deepEqual(await sb.calls(), []);
});

test("live submit posts one review with accepted comments and freezes them", async () => {
  const d = draft();
  const r = await submit(pr, d, { event: "COMMENT", body: "overall" });
  assert.equal(r.dryRun, false);
  const post = (await sb.calls()).find((c) => c.args.includes("--method"))!;
  assert.ok(post.args.includes("repos/acme/shop/pulls/7/reviews"));
  assert.ok(post.args.includes("--include"));
  const sent = JSON.parse(post.input!);
  assert.equal(sent.event, "COMMENT");
  assert.equal(sent.commit_id, "abc1234def");
  assert.equal(sent.body, "overall");
  assert.deepEqual(sent.comments.map((c: any) => c.path + ":" + c.line), ["a.ts:3"]);
  assert.deepEqual(d.comments.map((c) => c.status), ["posted", "pending"]);
  assert.equal(d.reviewMessage, undefined);
  const saved = await loadDraft(KEY);
  assert.ok(saved?.submittedAt);
  assert.equal(saved?.reviewMessage, undefined);
});

test("general PR comments are included in the review body and do not depend on the draft head", async () => {
  await sb.routes([{ match: "headRefOid", stdout: "newhead\n" }, { match: "--method POST", stdout: "{}" }]);
  const d = emptyDraft(KEY, "oldhead");
  d.comments.push({
    id: "general", title: "Overall", path: "", line: 0, scope: "general", side: "RIGHT", severity: "optional",
    body: "Overall, this looks good.", status: "accepted", edited: false,
  });

  const r = await submit(pr, d, { event: "COMMENT", body: "Thanks for the change." });
  assert.equal(r.payload.commit_id, "newhead");
  assert.equal(r.payload.body, "Thanks for the change.\n\nOverall, this looks good.");
  assert.deepEqual(r.payload.comments, []);
  const sent = JSON.parse((await sb.calls()).find((c) => c.args.includes("--method"))!.input!);
  assert.equal(sent.body, r.payload.body);
  assert.deepEqual(d.comments.map((c) => c.status), ["posted"]);
});

test("a suggested review body submits as a Comment even with no inline comments", async () => {
  const d = emptyDraft(KEY, "abc1234def");
  d.sessionId = "s1";
  const body = "Please resolve the failing CI check and complete CloudTrail verification.";
  d.reviewMessage = body;
  const r = await submit(pr, d, { event: "COMMENT", body });
  assert.equal(r.payload.event, "COMMENT");
  assert.equal(r.payload.body, body);
  assert.deepEqual(r.payload.comments, []);
  const post = (await sb.calls()).find((c) => c.args.includes("--method"))!;
  assert.equal(JSON.parse(post.input!).body, body);
  assert.equal((await loadDraft(KEY))?.reviewMessage, undefined);
});

test("a second submit does not resend posted comments", async () => {
  const d = draft();
  await submit(pr, d, { event: "COMMENT", body: "first" });
  await sb.routes([{ match: "headRefOid", stdout: "abc1234def\n" }, { match: "--method POST", stdout: "{}" }]);
  await submit(pr, d, { event: "APPROVE" });
  const post = (await sb.calls()).find((c) => c.args.includes("--method"))!;
  assert.deepEqual(JSON.parse(post.input!).comments, []);
});

test("refuses to post when the PR head moved since the draft", async () => {
  await sb.routes([{ match: "headRefOid", stdout: "fff9999aaa\n" }]);
  await assert.rejects(submit(pr, draft(), { event: "COMMENT" }), /changed while reviewing/);
  assert.ok(!(await sb.calls()).some((c) => c.args.includes("--method")));
});

test("refuses mixed old and new accepted inline comments until outdated ones are dropped", async () => {
  await sb.routes([{ match: "headRefOid", stdout: "newhead\n" }, { match: "--method POST", stdout: "{}" }]);
  const d = draft();
  d.comments.push({ ...d.comments[0], id: "new", body: "new", headSha: "newhead" });
  await assert.rejects(submit(pr, d, { event: "COMMENT" }), /changed while reviewing/);
  assert.ok(!(await sb.calls()).some((c) => c.args.includes("--method")));
  d.comments[0].status = "dropped";
  const result = await submit(pr, d, { event: "COMMENT" });
  assert.equal(result.payload.commit_id, "newhead");
  assert.deepEqual(result.payload.comments.map((c) => c.body), ["new"]);
});

test("refuses a previously current manual comment after another update", async () => {
  await sb.routes([{ match: "headRefOid", stdout: "laterhead\n" }]);
  const d = draft();
  d.comments[0].headSha = "newhead";
  await assert.rejects(submit(pr, d, { event: "COMMENT" }), /changed while reviewing/);
});

test("an approval with no accepted comments goes through on the current head", async () => {
  await sb.routes([{ match: "headRefOid", stdout: "fff9999aaa\n" }, { match: "--method POST", stdout: "{}" }]);
  const d = draft();
  d.comments.forEach((c) => (c.status = "dropped"));
  await submit(pr, d, { event: "APPROVE" });
  const post = (await sb.calls()).find((c) => c.args.includes("--method"))!;
  assert.equal(JSON.parse(post.input!).commit_id, "fff9999aaa");
});

test("resolves the chosen threads, after the review is posted", async () => {
  await submit(pr, draft(), { event: "COMMENT", resolveThreadIds: ["T1", "T2"] });
  const calls = await sb.calls();
  const resolves = calls.filter((c) => c.args.includes("graphql"));
  assert.equal(resolves.length, 2);
  assert.ok(resolves[0].args.some((a) => a === "id=T1"));
  assert.ok(resolves[1].args.some((a) => a === "id=T2"));
  const post = calls.findIndex((c) => c.args.includes("--method"));
  assert.ok(post >= 0 && calls.findIndex((c) => c.args.includes("graphql")) > post);
});

test("a failing thread resolution never loses or repeats the posted review", async () => {
  await sb.routes([
    { match: "headRefOid", stdout: "abc1234def\n" },
    { match: "api graphql", stderr: "boom", code: 1 },
    { match: "--method POST", stdout: "{}" },
  ]);
  const d = draft();
  await assert.rejects(submit(pr, d, { event: "COMMENT", resolveThreadIds: ["T1"] }), /review was posted, but 1 of 1 threads/);
  assert.deepEqual(d.comments.map((c) => c.status), ["posted", "pending"]);
  assert.ok((await loadDraft(KEY))?.submittedAt);
});

test("a resolution that fails does not stop the review from being posted", async () => {
  await sb.routes([
    { match: "headRefOid", stdout: "abc1234def\n" },
    { match: "api graphql", stderr: "nope", code: 1 },
    { match: "--method POST", stdout: "{}" },
  ]);
  await assert.rejects(submit(pr, draft(), { event: "APPROVE", resolveThreadIds: ["T1"] }));
  assert.equal((await sb.calls()).filter((c) => c.args.includes("--method")).length, 1);
});

test("resolving threads alone does not post an empty review", async () => {
  const r = await submit(pr, emptyDraft(KEY, "abc1234def"), { event: "COMMENT", resolveThreadIds: ["T1"] });
  assert.deepEqual(r.resolved, ["T1"]);
  assert.ok(!(await sb.calls()).some((c) => c.args.includes("--method")));
});

test("nothing to submit is an error", async () => {
  await assert.rejects(submit(pr, emptyDraft(KEY, "abc1234def"), { event: "COMMENT" }), /Nothing to submit/);
});

test("approving with an empty draft posts and does not keep a draft", async () => {
  await submit({ ...pr, number: 8 }, emptyDraft("acme/shop#8", "abc1234def"), { event: "APPROVE", body: "LGTM" });
  const post = (await sb.calls()).find((c) => c.args.includes("--method"))!;
  assert.equal(JSON.parse(post.input!).event, "APPROVE");
  assert.equal(await loadDraft("acme/shop#8"), null);
});

test("gh failures surface as errors and leave comments unposted", async () => {
  await sb.routes([{ match: "headRefOid", stdout: "abc1234def\n" }, { match: "--method POST", stderr: "HTTP 422", code: 1 }]);
  const d = draft();
  await assert.rejects(submit(pr, d, { event: "COMMENT" }), /HTTP 422/);
  assert.equal(d.comments[0].status, "accepted");
});

test("GitHub review validation failures include safe response details", async () => {
  await sb.routes([
    { match: "headRefOid", stdout: "abc1234def\n" },
    {
      match: "--method POST",
      stdout: "HTTP/2 422 Unprocessable Entity\r\nx-github-request-id: GH-123\r\n\r\n" +
        JSON.stringify({ message: "Validation Failed", errors: [{ field: "line", code: "invalid" }] }),
      stderr: "gh: Unprocessable Entity (HTTP 422)",
      code: 1,
    },
  ]);
  await assert.rejects(submit(pr, draft(), { event: "COMMENT" }), (error: Error) => {
    assert.match(error.message, /Validation Failed/);
    assert.match(error.message, /line: invalid/);
    assert.match(error.message, /GH-123/);
    return true;
  });
});

test("stale draft saved earlier is untouched by a failed submit", async () => {
  const d = draft();
  await saveDraft(d);
  await sb.routes([{ match: "headRefOid", stdout: "other\n" }]);
  await assert.rejects(submit(pr, d, { event: "COMMENT" }));
  assert.equal((await loadDraft(KEY))?.comments[0].status, "accepted");
});
