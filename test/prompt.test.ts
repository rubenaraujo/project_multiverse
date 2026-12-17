import { test } from "node:test";
import assert from "node:assert/strict";
import { sandbox } from "./helpers.js";

const sb = await sandbox();
const { assertReviewMessage, buildAskPrompt, buildReviewPrompt, buildReReviewContext, buildSystemPrompt, buildPolishSystemPrompt, buildValidateSystemPrompt, ValidateSchema, DraftSchema, PolishSchema, ReplySchema } = await import("../src/prompt.js");
const { preferencesPrompt, sanitize, saveSettings, loadSettings, DEFAULTS } = await import("../src/settings.js");
const { writeRuleSections, readRuleSections } = await import("../src/rules.js");

const base = { title: "T", body: "", author: "bob", headSha: "abc", ci: "passing", discussion: "", diff: "DIFF" };

test("review prompt shows placeholders for empty description and discussion", () => {
  const p = buildReviewPrompt(base);
  assert.match(p, /Title: T/);
  assert.match(p, /Description:\n\(empty\)/);
  assert.match(p, /Existing discussion \(do not repeat\):\n\(none\)/);
  assert.ok(!p.includes("Re-review context"));
});

test("Ask AI prompt requests readable Markdown without forcing a template", () => {
  const prompt = buildAskPrompt("Why is this risky?", "Question about this proposed comment:\n\n");
  assert.ok(prompt.startsWith("Question about this proposed comment:\n\nWhy is this risky?"));
  assert.match(prompt, /direct answer or a one-sentence takeaway/);
  assert.match(prompt, /fenced code blocks with a language tag/);
  assert.match(prompt, /Keep simple answers conversational and brief/);
  assert.match(prompt, /Avoid Markdown tables/);
  assert.match(prompt, /multiverse:\/\/diff\?path=/);
  assert.match(prompt, /Distinguish facts verified in the code from uncertainty/);
});

test("review prompt includes re-review context and truncates huge diffs", () => {
  assert.match(buildReviewPrompt({ ...base, reReview: "check old threads" }), /Re-review context:\ncheck old threads/);
  const big = buildReviewPrompt({ ...base, diff: "x".repeat(500_000) });
  assert.match(big, /\[diff truncated at 400000 characters\]/);
  assert.ok(big.length < 410_000);
});

test("re-review context requires checking resolved and open reviewer threads against current code", () => {
  const context = buildReReviewContext([
    {
      path: "src/role.ts", line: 12, isResolved: true, resolvedBy: "me",
      comments: [{ author: "me", body: "The role mapping still trusts the wrong account." }],
    },
    {
      path: "src/policy.ts", line: 8, isResolved: false,
      comments: [
        { author: "me", body: "This policy may allow access." },
        { author: "author", body: "I changed the condition." },
      ],
    },
    {
      path: "src/other.ts", line: 3, isResolved: true,
      comments: [{ author: "someone-else", body: "Unrelated review." }],
    },
  ], "me");
  assert.match(context!, /resolved by me thread at src\/role\.ts:12/);
  assert.match(context!, /workflow state, not evidence that the underlying issue was fixed/);
  assert.match(context!, /when its path is not in the diff, read that file with get_file/);
  assert.match(context!, /Ignore merge dependencies and other merge prerequisites/);
  assert.match(context!, /Never ask the author to get another reviewer to re-review/);
  assert.match(context!, /The role mapping still trusts the wrong account/);
  assert.match(context!, /open thread at src\/policy\.ts:8/);
  assert.match(context!, /author\/other: I changed the condition/);
  assert.ok(!context!.includes("Unrelated review"));
  assert.equal(buildReReviewContext([], "me"), undefined);
});

test("review prompt uses sibling PR diffs as context without reviewing them", () => {
  const prompt = buildReviewPrompt({
    ...base,
    relatedPullRequests: [{ repo: "acme/api", number: 42, title: "CDHX-12345 API", diff: "SIBLING_DIFF" }],
  });
  assert.match(prompt, /Related pull requests for feature context only/);
  assert.match(prompt, /acme\/api#42: CDHX-12345 API/);
  assert.match(prompt, /SIBLING_DIFF/);
  assert.match(prompt, /review only the target PR above/);
});

test("preferences reflect language, tone, strictness, length and the comment cap", () => {
  const p = preferencesPrompt(sanitize({ language: "Portuguese", tone: "direct", strictness: "strict", length: "brief", maxComments: 5, suggestionBlocks: false, instructions: [] }));
  assert.match(p, /in Portuguese/);
  assert.match(p, /Be direct/);
  assert.match(p, /highly confident/);
  assert.match(p, /one or two sentences/);
  assert.match(p, /at most 5 comments/);
  assert.match(p, /Do not use suggestion blocks/);
});

test("only enabled instructions reach the prompt, no cap line when unlimited", () => {
  const p = preferencesPrompt(sanitize({ maxComments: 0, instructions: [{ id: "a", text: "Mind the DB", enabled: true }, { id: "b", text: "Secret off", enabled: false }] }));
  assert.match(p, /Mind the DB/);
  assert.ok(!p.includes("Secret off"));
  assert.ok(!p.includes("at most"));
});

test("system prompt contains rules but never switched-off rules", async () => {
  const sections = await readRuleSections();
  const item = sections[0].items[0];
  await writeRuleSections(sections.map((s, i) => (i === 0 ? { ...s, items: s.items.map((it, j) => (j === 0 ? { ...it, enabled: false } : it)) } : s)));
  const sys = await buildSystemPrompt("acme/shop");
  assert.match(sys, /# Review rules/);
  assert.ok(!sys.includes(item.text));
  assert.match(sys, /You never post anything/);
  assert.match(sys, /The recommendation is the GitHub review verdict, not a count of proposed inline comments/);
  assert.match(sys, /Do not treat merge order, dependencies on other PRs, branch updates, deployment sequencing/);
  assert.match(sys, /The author owns merge sequencing; the reviewer decides whether to approve this PR/);
  assert.match(sys, /For a Comment due to CI, write one short sentence/);
  assert.match(sys, /Never ask the author to get another reviewer to re-review/);
  assert.match(await buildPolishSystemPrompt("acme/shop"), /polish a pull request comment/);
  assert.match(await buildValidateSystemPrompt("acme/shop"), /Use get_file/);
  assert.equal(ValidateSchema.safeParse({ verdict: "maybe", explanation: "x" }).success, false);
});

test("a matching profile adds its instructions to the system prompt", async () => {
  await sb.routes([{ match: "api user", stdout: "me\n" }]);
  await saveSettings({ profiles: [{ id: "p1", name: "Shop", patterns: ["acme/*"], style: {}, instructions: [{ id: "i1", text: "Shop-only rule", enabled: true }] }] });
  assert.match(await buildSystemPrompt("acme/shop"), /Shop-only rule/);
  assert.ok(!(await buildSystemPrompt("other/repo")).includes("Shop-only rule"));
});

test("the JSON schema sent to the model has no min/max (the API rejects them on integers)", async () => {
  const { z } = await import("zod");
  for (const schema of [DraftSchema, PolishSchema, ReplySchema]) {
    const json = JSON.stringify(z.toJSONSchema(schema));
    assert.ok(!/"(minimum|maximum)"/.test(json), json);
  }
});

test("DraftSchema accepts a valid draft and rejects bad enums", () => {
  const ok = { comments: [{ title: "t", path: "a", line: 1, startLine: null, side: "RIGHT", severity: "blocker", body: "b", suggestion: null }], considered: 1, dropped: 0, skimmed: [], summary: "s", recommendation: "comment", reviewMessage: "Please investigate the failing check." };
  assert.ok(DraftSchema.safeParse(ok).success);
  assert.ok(!DraftSchema.safeParse({ ...ok, recommendation: "merge" }).success);
  assert.ok(!DraftSchema.safeParse({ ...ok, comments: [{ ...ok.comments[0], side: "MIDDLE" }] }).success);
  assert.ok(!DraftSchema.safeParse(({ ...ok, reviewMessage: undefined })).success);
  assert.ok(PolishSchema.safeParse({ body: "x", suggestion: null, note: null }).success);
});

test("recommendations that need a review body cannot yield an empty Comment or Request changes submission", () => {
  const baseOutput = {
    comments: [], considered: 0, dropped: 0, skimmed: [], summary: "Assessment",
    recommendation: "comment" as const, reviewMessage: null,
  };
  assert.throws(() => assertReviewMessage(baseOutput), /comment recommendation needs a review message/);
  assert.throws(() => assertReviewMessage({ ...baseOutput, recommendation: "request_changes" }), /request changes recommendation needs a review message/);
  assert.equal(assertReviewMessage({ ...baseOutput, reviewMessage: "Please resolve the failed CI check." }).reviewMessage,
    "Please resolve the failed CI check.");
  assert.equal(assertReviewMessage({ ...baseOutput, recommendation: "approve" }).recommendation, "approve");
});

test("settings persist, fall back to defaults on corrupt files and keep posting on by default", async () => {
  assert.equal(DEFAULTS.allowPosting, true);
  const saved = await saveSettings({ language: "German", pollSeconds: 1, parallelReviews: 99 });
  assert.equal(saved.pollSeconds, 30);
  assert.equal(saved.parallelReviews, 4);
  assert.equal((await loadSettings()).language, "German");
  const { writeFile } = await import("node:fs/promises");
  await writeFile(`${sb.env.PR_REVIEW_DATA}/settings.json`, "{not json");
  assert.deepEqual(await loadSettings(), sanitize({}));
});

test("hosts: invalid values are dropped and the main host is not repeated in extras", () => {
  const s = sanitize({ host: "Ghe.Example.com", extraHosts: ["ghe.example.com", "github.com", "bad host!", "github.com"] });
  assert.equal(s.host, "ghe.example.com");
  assert.deepEqual(s.extraHosts, ["github.com"]);
  assert.equal(sanitize({ host: "http://evil" }).host, "");
});
