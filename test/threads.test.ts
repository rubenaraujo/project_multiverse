import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { sandbox, json } from "./helpers.js";

const sb = await sandbox();
const { replyToThread, setThreadResolved } = await import("../src/threads.js");
const { saveSettings } = await import("../src/settings.js");

beforeEach(async () => {
  await saveSettings({ allowPosting: true });
  await sb.routes([{ match: "api graphql", stdout: json({ data: {} }) }]);
});

const queries = async () => (await sb.calls()).map((c) => c.args.find((a) => a.startsWith("query=")) ?? "");

test("reply posts to the thread and can resolve it afterwards", async () => {
  const r = await replyToThread("T1", "  thanks, looks good ", true);
  assert.equal(r.dryRun, false);
  const q = await queries();
  assert.equal(q.length, 2);
  assert.match(q[0], /addPullRequestReviewThreadReply/);
  assert.match(q[1], /resolveReviewThread/);
  const first = (await sb.calls())[0].args;
  assert.ok(first.includes("body=thanks, looks good"));
});

test("reply without resolve leaves the thread open", async () => {
  await replyToThread("T1", "still broken", false);
  assert.equal((await queries()).length, 1);
});

test("an empty reply is rejected", async () => {
  await assert.rejects(replyToThread("T1", "   ", false), /Write a reply/);
  assert.equal((await queries()).length, 0);
});

test("resolve and unresolve use their own mutations", async () => {
  await setThreadResolved("T1", true);
  await setThreadResolved("T1", false);
  const q = await queries();
  assert.match(q[0], /\bresolveReviewThread/);
  assert.match(q[1], /unresolveReviewThread/);
});

test("with posting off nothing is sent to GitHub", async () => {
  await saveSettings({ allowPosting: false });
  assert.deepEqual(await replyToThread("T1", "hi", true), { dryRun: true });
  assert.deepEqual(await setThreadResolved("T1", true), { dryRun: true });
  assert.equal((await queries()).length, 0);
});
