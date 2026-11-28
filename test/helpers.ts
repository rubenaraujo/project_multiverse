import { chmod, cp, mkdir, mkdtemp, readFile, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { delimiter, join } from "node:path";

export interface Route {
  /** Substring searched in the gh arguments joined by spaces. First match wins. */
  match: string;
  stdout?: string;
  stderr?: string;
  code?: number;
}

export interface Call {
  args: string[];
  host?: string;
  /** Content of the file passed with --input, if any. */
  input?: string;
}

const FAKE_GH = `#!/usr/bin/env node
const fs = require("fs");
const dir = process.env.FAKE_GH_DIR;
const args = process.argv.slice(2);
const i = args.indexOf("--input");
const call = { args, host: process.env.GH_HOST };
if (i >= 0) call.input = fs.readFileSync(args[i + 1], "utf8");
fs.appendFileSync(dir + "/calls.jsonl", JSON.stringify(call) + "\\n");
const routes = JSON.parse(fs.readFileSync(dir + "/routes.json", "utf8"));
const line = args.join(" ");
const r = routes.find((x) => line.includes(x.match));
if (!r) { process.stderr.write("fake gh: no route for " + line); process.exit(1); }
if (r.stderr) process.stderr.write(r.stderr);
process.stdout.write(r.stdout ?? "");
process.exit(r.code ?? 0);
`;

/**
 * Isolated environment: copy of the skill, empty data dir and a fake "gh" first on PATH,
 * so tests never touch real settings, drafts or GitHub. Call before importing anything from src/.
 */
export async function sandbox() {
  const tmp = await mkdtemp(join(tmpdir(), "prr-test-"));
  await cp(join(import.meta.dirname, "../skill"), join(tmp, "skill"), { recursive: true });
  await mkdir(join(tmp, "bin"));
  await writeFile(join(tmp, "bin/gh"), FAKE_GH);
  await chmod(join(tmp, "bin/gh"), 0o755);
  await writeFile(join(tmp, "routes.json"), "[]");
  await writeFile(join(tmp, "calls.jsonl"), "");
  const env = {
    SKILL_DIR: join(tmp, "skill"),
    PR_REVIEW_DATA: join(tmp, "data"),
    FAKE_GH_DIR: tmp,
    GH_HOST: "github.test",
    PATH: `${join(tmp, "bin")}${delimiter}${process.env.PATH}`,
  };
  Object.assign(process.env, env);
  return {
    tmp,
    env,
    async routes(r: Route[]) {
      await writeFile(join(tmp, "routes.json"), JSON.stringify(r));
      await writeFile(join(tmp, "calls.jsonl"), "");
    },
    async calls(): Promise<Call[]> {
      const text = await readFile(join(tmp, "calls.jsonl"), "utf8");
      return text.split("\n").filter(Boolean).map((l) => JSON.parse(l));
    },
  };
}

export const json = (v: unknown) => JSON.stringify(v);

export const DIFF = `diff --git a/src/a.py b/src/a.py
index 111..222 100644
--- a/src/a.py
+++ b/src/a.py
@@ -1,3 +1,4 @@
 one
-two
+two2
+three
 four
`;
