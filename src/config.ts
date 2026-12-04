import { cpSync, existsSync, renameSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { logWarn } from "./log.js";

/** Settings and drafts moved from ~/.pr-review-app when the app was renamed; carry them over once. */
function defaultDataDir(): string {
  const next = join(homedir(), ".multiverse");
  const old = join(homedir(), ".pr-review-app");
  if (!existsSync(next) && existsSync(old)) {
    try { renameSync(old, next); }
    catch (e) { logWarn("data_directory.migration_failed", e, { from: "legacy", to: "current" }); return old; }
  }
  return next;
}

const root = join(dirname(fileURLToPath(import.meta.url)), "..");

/** Inside Multiverse.app the bundled skill is read-only and replaced on update, so edits live in the data dir, seeded once from the bundle. */
function resolveSkillDir(dataDir: string): string {
  if (process.env.SKILL_DIR) return process.env.SKILL_DIR;
  const bundled = join(root, "skill");
  if (!bundled.includes(".app/")) return bundled;
  const dir = join(dataDir, "skill");
  if (!existsSync(dir)) cpSync(bundled, dir, { recursive: true });
  return dir;
}

const dataDir = process.env.PR_REVIEW_DATA ?? defaultDataDir();

export const config = {
  // Replaced at startup and whenever the host setting changes (see hosts.ts).
  host: process.env.GH_HOST ?? "github.com",
  skillDir: resolveSkillDir(dataDir),
  dataDir,
  port: Number(process.env.PORT ?? 4317),
  model: process.env.REVIEW_MODEL ?? "auto",
  // Posting is off unless explicitly enabled, so nothing is written to a PR by accident.
  allowPosting: process.env.ALLOW_POSTING !== "0",
};
