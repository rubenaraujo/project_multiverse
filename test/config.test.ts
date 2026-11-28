import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import { mkdir, mkdtemp, readFile, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

const srcConfig = join(import.meta.dirname, "../src/config.ts");

function dataDirFor(home: string): string {
  const env: NodeJS.ProcessEnv = { ...process.env, HOME: home };
  delete env.PR_REVIEW_DATA;
  return execFileSync(process.execPath, ["--import", "tsx", "-e", `import("${srcConfig}").then((m) => console.log(m.config.dataDir))`], { env, encoding: "utf8" }).trim();
}

test("data from the old ~/.pr-review-app folder is moved to ~/.multiverse once", async () => {
  const home = await mkdtemp(join(tmpdir(), "prr-home-"));
  await mkdir(join(home, ".pr-review-app"));
  await writeFile(join(home, ".pr-review-app/settings.json"), '{"language":"German"}');
  assert.equal(dataDirFor(home), join(home, ".multiverse"));
  assert.equal(await readFile(join(home, ".multiverse/settings.json"), "utf8"), '{"language":"German"}');
  assert.ok(!existsSync(join(home, ".pr-review-app")));
  assert.equal(dataDirFor(home), join(home, ".multiverse"));
});

test("an existing ~/.multiverse is never overwritten by the old folder", async () => {
  const home = await mkdtemp(join(tmpdir(), "prr-home-"));
  await mkdir(join(home, ".pr-review-app"));
  await mkdir(join(home, ".multiverse"));
  await writeFile(join(home, ".multiverse/settings.json"), "new");
  assert.equal(dataDirFor(home), join(home, ".multiverse"));
  assert.equal(await readFile(join(home, ".multiverse/settings.json"), "utf8"), "new");
  assert.ok(existsSync(join(home, ".pr-review-app")));
});

test("PR_REVIEW_DATA still wins", () => {
  const out = execFileSync(process.execPath, ["--import", "tsx", "-e", `import("${srcConfig}").then((m) => console.log(m.config.dataDir))`], { env: { ...process.env, PR_REVIEW_DATA: "/tmp/custom-data" }, encoding: "utf8" }).trim();
  assert.equal(out, "/tmp/custom-data");
});
