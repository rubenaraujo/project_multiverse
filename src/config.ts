import { existsSync, renameSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

/** Settings and drafts moved from ~/.pr-review-app when the app was renamed; carry them over once. */
function defaultDataDir(): string {
  const next = join(homedir(), ".multiverse");
  const old = join(homedir(), ".pr-review-app");
  if (!existsSync(next) && existsSync(old)) {
    try { renameSync(old, next); } catch { return old; }
  }
  return next;
}

const root = join(dirname(fileURLToPath(import.meta.url)), "..");

export const config = {
  // Replaced at startup and whenever the host setting changes (see hosts.ts).
  host: process.env.GH_HOST ?? "github.com",
  skillDir: process.env.SKILL_DIR ?? join(root, "skill"),
  dataDir: process.env.PR_REVIEW_DATA ?? defaultDataDir(),
  port: Number(process.env.PORT ?? 4317),
  model: process.env.REVIEW_MODEL ?? "auto",
  // Posting is off unless explicitly enabled, so nothing is written to a PR by accident.
  allowPosting: process.env.ALLOW_POSTING !== "0",
};
