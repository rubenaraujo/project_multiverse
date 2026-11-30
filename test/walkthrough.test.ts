import { test } from "node:test";
import assert from "node:assert/strict";
import { indexDiff } from "../src/diff.js";
import { clearDecisions, setDecision, verifyWalkthrough, type WalkthroughOutput } from "../src/walkthrough.js";

const diff = ["diff --git a/a.py b/a.py", "--- a/a.py", "+++ b/a.py", "@@ -1,2 +1,3 @@", " keep", "+new line", " tail", "diff --git a/b.py b/b.py", "--- a/b.py", "+++ b/b.py", "@@ -1 +1 @@", "-x", "+y"].join("\n");
const files = new Map([["a.py", ["keep", "new line", "tail"]], ["lib.py", ["def f():", "    return 1"]]]);
const claim = (path: string, startLine: number, endLine: number, quote: string) => ({ text: "t", path, startLine, endLine, quote });
const step = (claims: ReturnType<typeof claim>[]) => ({ label: "L", title: "T", risk: "low" as const, claims, checks: [] });
const run = (steps: WalkthroughOutput["steps"]) => verifyWalkthrough({ overview: "o", steps }, files, indexDiff(diff), { key: "k", headSha: "s" });

test("keeps claims whose quote is in the cited lines and reads the snippet from the file", () => {
  const w = run([step([claim("a.py", 1, 3, "  new   line"), claim("lib.py", 1, 2, "return 1")])]);
  assert.equal(w.steps[0].claims.length, 2);
  assert.deepEqual(w.steps[0].claims[0].snippet.map((l) => [l.line, l.text]), [[1, "keep"], [2, "new line"], [3, "tail"]]);
  assert.equal(w.steps[0].claims[0].changed, true);
  assert.equal(w.steps[0].claims[1].changed, false);
  assert.equal(w.dropped, 0);
});

test("drops claims with a wrong quote, a missing file or a quote found nowhere, and steps left empty", () => {
  const w = run([
    step([claim("a.py", 1, 3, "invented"), claim("nope.py", 1, 1, "x"), claim("a.py", 2, 9, "ghost"), claim("a.py", 2, 2, "new line")]),
    step([claim("a.py", 1, 1, "nothing here")]),
  ]);
  assert.equal(w.steps.length, 1);
  assert.equal(w.steps[0].claims.length, 1);
  assert.equal(w.dropped, 5);
});

test("lists changed files that no step cites", () => {
  assert.deepEqual(run([step([claim("a.py", 2, 2, "new line")])]).uncovered, ["b.py"]);
});

test("stores and clears a decision for an existing step only", () => {
  const w = run([step([claim("a.py", 2, 2, "new line")])]);
  setDecision(w, 0, "doubt");
  assert.deepEqual(w.decisions, { "0": "doubt" });
  setDecision(w, 0, null);
  assert.deepEqual(w.decisions, {});
  assert.throws(() => setDecision(w, 3, "good"));
  setDecision(w, 0, "problem");
  clearDecisions(w);
  assert.deepEqual(w.decisions, {});
});

test("keeps a claim whose quote sits beyond the snippet cap, showing the quoted line", () => {
  const long = Array.from({ length: 40 }, (_, i) => `line ${i + 1}`);
  const w = verifyWalkthrough({ overview: "o", steps: [step([claim("long.py", 1, 40, "line 30")])] }, new Map([["long.py", long]]), indexDiff(diff), { key: "k", headSha: "s" });
  const lines = w.steps[0].claims[0].snippet.map((l) => l.text);
  assert.equal(lines.length, 12);
  assert.ok(lines.includes("line 30"));
});

test("moves a claim whose lines are off to where the quote really is", () => {
  const w = run([step([claim("a.py", 3, 3, "new line")])]);
  assert.equal(w.steps[0].claims[0].startLine, 2);
  assert.equal(w.dropped, 0);
});

test("a quote too short to prove anything drops the claim, and the reason is reported", () => {
  const reasons: string[] = [];
  const w = verifyWalkthrough({ overview: "o", steps: [step([claim("a.py", 1, 3, "}")]), step([claim("a.py", 1, 1, "missing text")])] }, files, indexDiff(diff), { key: "k", headSha: "s" }, (r) => reasons.push(r));
  assert.equal(w.steps.length, 0);
  assert.equal(reasons.length, 4);
  assert.match(reasons[0], /too short/);
  assert.match(reasons[1], /no claim survived/);
  assert.match(reasons[2], /quote not found/);
});
