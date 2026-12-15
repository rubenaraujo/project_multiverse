import { test } from "node:test";
import assert from "node:assert/strict";
import { sandbox } from "./helpers.js";

const sb = await sandbox();
const { loadWalkthrough, saveWalkthrough, walkthroughQuestionPrompt, clearDecisions } = await import("../src/walkthrough.js");
const { askWalkthrough, decideStep } = await import("../src/service.js");
type Walkthrough = import("../src/walkthrough.js").Walkthrough;

test("step conversations survive reload and only their own history enters the prompt", async () => {
  const w: Walkthrough = {
    key: "acme/shop#1", headSha: "abc", createdAt: "now", overview: "feature",
    steps: [
      { label: "first", title: "First step", risk: "low", claims: [], files: [], checks: ["Check one"] },
      { label: "second", title: "Second step", risk: "high", claims: [], files: [], checks: [] },
    ],
    uncovered: [], dropped: 0, decisions: { "0": "doubt" },
    conversations: {
      "0": [{ id: "1", role: "user", content: "Initial question" }, { id: "2", role: "assistant", content: "Initial answer" }],
      "1": [{ id: "3", role: "user", content: "Different step" }],
    },
  };
  await saveWalkthrough(w);
  const reloaded = await loadWalkthrough(w.key, w.headSha);
  assert.ok(reloaded);
  const prompt = walkthroughQuestionPrompt(reloaded, 0, "Why?");
  assert.match(prompt, /First step/);
  assert.match(prompt, /Initial question/);
  assert.match(prompt, /Initial answer/);
  assert.match(prompt, /Why\?/);
  assert.doesNotMatch(prompt, /Different step/);
  assert.throws(() => walkthroughQuestionPrompt(reloaded, 2, "Why?"), /Unknown walkthrough step/);
  clearDecisions(reloaded);
  assert.equal(reloaded.conversations?.["0"].length, 2);
});

test("follow-up questions use and persist the conversation without losing concurrent decisions", async () => {
  const pr = { owner: "acme", repo: "shop", number: 2 };
  await sb.routes([{ match: "pr view 2", stdout: JSON.stringify({ headRefOid: "abc" }) }]);
  const w: Walkthrough = {
    key: "acme/shop#2", headSha: "abc", createdAt: "first", overview: "feature",
    steps: [{ label: "step", title: "Test", risk: "low", claims: [], files: [], checks: [] }],
    uncovered: [], dropped: 0, decisions: {},
  };
  await saveWalkthrough(w);
  const first = await askWalkthrough(pr, 0, "abc", "first", "Why?", async () => "Because of the code.");
  assert.deepEqual(first.map((m) => m.content), ["Why?", "Because of the code."]);
  const second = await askWalkthrough(pr, 0, "abc", "first", "Where?", async (_pr, sha, prompt) => {
    assert.equal(sha, "abc");
    assert.match(prompt, /Why\?/);
    assert.match(prompt, /Because of the code/);
    await decideStep(pr, 0, "doubt");
    return "In the handler.";
  });
  assert.equal(second.length, 4);
  const reloaded = await loadWalkthrough(w.key, w.headSha);
  assert.equal(reloaded?.decisions["0"], "doubt");
  assert.deepEqual(reloaded?.conversations?.["0"], second);
  await assert.rejects(askWalkthrough(pr, 0, "abc", "old", "Why?", async () => "unused"), /changed/);
  await assert.rejects(askWalkthrough(pr, 0, "abc", "first", "Retry?", async () => { throw new Error("AI failed"); }), /AI failed/);
  assert.deepEqual((await loadWalkthrough(w.key, w.headSha))?.conversations?.["0"], second);
  await assert.rejects(askWalkthrough(pr, 0, "abc", "first", "Regenerated?", async () => {
    await saveWalkthrough({ ...w, createdAt: "new" });
    return "obsolete";
  }), /changed while/);
  assert.equal((await loadWalkthrough(w.key, w.headSha))?.conversations, undefined);
});
