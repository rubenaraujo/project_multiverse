import { test } from "node:test";
import assert from "node:assert/strict";
import { cp, mkdtemp, readFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

const tmp = await mkdtemp(join(tmpdir(), "prr-"));
await cp(join(import.meta.dirname, "../skill"), join(tmp, "skill"), { recursive: true });
process.env.SKILL_DIR = join(tmp, "skill");
process.env.PR_REVIEW_DATA = join(tmp, "data");
const { exportXml, importXml } = await import("../src/transfer.js");
const { loadSettings, saveSettings } = await import("../src/settings.js");
const { readRuleSections, writeRuleSections } = await import("../src/rules.js");

test("export then import round-trips settings and rules", async () => {
  await saveSettings({
    ignoredRepos: ["a/b"], tone: "direct", maxComments: 7, language: "Português",
    ticketRegex: String.raw`TASK-\d+`, ticketRegexByRepo: { "a/b": String.raw`ABC-\d+` },
    instructions: [{ id: "1", text: "Check <unused> & dead code", enabled: false }],
  });
  const secs = await readRuleSections();
  secs[0].items[0].enabled = false;
  await writeRuleSections(secs);
  const xml = await exportXml();
  assert.match(xml, /<pr-review-config version="1">/);
  assert.doesNotMatch(xml, /allowPosting/);
  assert.match(xml, /enabled="false"/);

  await saveSettings({});
  const r = await importXml(xml);
  assert.ok(r.sections > 0 && r.rules > 0);
  const s = await loadSettings();
  assert.deepEqual(s.ignoredRepos, ["a/b"]);
  assert.equal(s.tone, "direct");
  assert.equal(s.maxComments, 7);
  assert.equal(s.language, "Português");
  assert.equal(s.ticketRegex, String.raw`TASK-\d+`);
  assert.deepEqual(s.ticketRegexByRepo, { "a/b": String.raw`ABC-\d+` });
  assert.deepEqual(s.instructions.map((i) => [i.text, i.enabled]), [["Check <unused> & dead code", false]]);
  assert.equal((await readRuleSections())[0].items[0].enabled, false);
  assert.equal(await exportXml(), xml);
});

test("import never changes the posting setting and rejects foreign files", async () => {
  await saveSettings({ allowPosting: false });
  const xml = (await exportXml()).replace("<settings>", "<settings><allowPosting>true</allowPosting>");
  await importXml(xml);
  assert.equal((await loadSettings()).allowPosting, false);
  await assert.rejects(importXml("<other/>"), /Not a Multiverse export/);
  await assert.rejects(importXml("   "), /empty/);
});

test("rules file stays valid markdown after import", async () => {
  const md = await readFile(join(tmp, "skill/references/review-rules.md"), "utf8");
  assert.match(md, /## Priority Areas/);
});

test("sources and profiles (with own rules) round-trip; host is not exported", async () => {
  await saveSettings({
    host: "ghe.example.com",
    sources: { myTeams: false, orgs: ["acme"], extraQuery: "label:urgent", limit: 50 },
    profiles: [{ id: "p1", name: "Backend", patterns: ["acme/api-*"], style: { tone: "direct", maxComments: 3, suggestionBlocks: false }, instructions: [{ id: "i", text: "No dead code", enabled: true }], customRules: true }],
  });
  const secs = await readRuleSections();
  secs[0].items[0].text = "Profile only rule";
  await writeRuleSections(secs, "p1");
  const xml = await exportXml();
  assert.doesNotMatch(xml, /ghe\.example\.com/);

  await saveSettings({ host: "", sources: {}, profiles: [] });
  await importXml(xml);
  const s = await loadSettings();
  assert.equal(s.host, "");
  assert.deepEqual([s.sources.myTeams, s.sources.orgs, s.sources.extraQuery, s.sources.limit], [false, ["acme"], "label:urgent", 50]);
  assert.equal(s.profiles.length, 1);
  assert.deepEqual(s.profiles[0].style, { tone: "direct", maxComments: 3, suggestionBlocks: false });
  assert.equal(s.profiles[0].customRules, true);
  assert.equal((await readRuleSections(s.profiles[0].id))[0].items[0].text, "Profile only rule");
});

test("an oversized import file is refused before parsing", async () => {
  await assert.rejects(importXml("<x>" + "a".repeat(2_100_000) + "</x>"), /too large/);
});
