import { test } from "node:test";
import assert from "node:assert/strict";
import { sandbox, json, DIFF } from "./helpers.js";

const sb = await sandbox();
const { addComment } = await import("../src/service.js");
const { emptyDraft, loadDraft, saveDraft } = await import("../src/drafts.js");
const { submit } = await import("../src/submit.js");
const pr = { owner: "acme", repo: "shop", number: 5 };
const key = "acme/shop#5";

test("new inline comments can be saved and posted after an earlier review, without posting old comments", async () => {
  await sb.routes([
    { match: "pr view 5 --repo acme/shop --json headRefOid", stdout: "newhead\n" },
    { match: "pr view 5", stdout: json({ headRefOid: "newhead" }) },
    { match: "pr diff 5", stdout: DIFF },
    { match: "--method POST", stdout: "{}" },
  ]);
  const old = emptyDraft(key, "oldhead");
  old.sessionId = "review";
  old.comments.push({ id: "old", title: "old", path: "src/a.py", line: 2, side: "RIGHT", severity: "optional", body: "old", status: "posted", edited: false });
  await saveDraft(old);

  const draft = await addComment(pr, { path: "src/a.py", line: 2, body: "new", headSha: "newhead" });
  assert.equal(draft.headSha, "oldhead");
  assert.equal(draft.comments[1].headSha, "newhead");
  assert.equal((await loadDraft(key))?.comments[1].body, "new");
  const result = await submit(pr, draft, { event: "COMMENT", dryRun: false });
  assert.equal(result.payload.commit_id, "newhead");
  assert.deepEqual(result.payload.comments.map((c) => c.body), ["new"]);
  const sent = JSON.parse((await sb.calls()).find((c) => c.args.includes("--method"))!.input!);
  assert.equal(sent.commit_id, "newhead");
});

test("comments cannot be attached to a diff that changed since it was viewed", async () => {
  await sb.routes([
    { match: "pr view 5 --repo acme/shop --json headRefOid", stdout: "newhead\n" },
    { match: "pr view 5", stdout: json({ headRefOid: "newhead" }) },
    { match: "pr diff 5", stdout: DIFF },
  ]);
  await assert.rejects(addComment(pr, { path: "src/a.py", line: 2, body: "new", headSha: "oldhead" }), /Refresh/);
  await sb.routes([
    { match: "pr view 5 --repo acme/shop --json headRefOid", stdout: "otherhead\n" },
    { match: "pr view 5", stdout: json({ headRefOid: "newhead" }) },
    { match: "pr diff 5", stdout: DIFF },
  ]);
  await assert.rejects(addComment(pr, { path: "src/a.py", line: 2, body: "new", headSha: "newhead" }), /Refresh/);
});
