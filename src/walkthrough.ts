import { z } from "zod";
import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { config } from "./config.js";
import type { DiffIndex } from "./diff.js";
import { logWarn } from "./log.js";

export const WalkthroughSchema = z.object({
  overview: z.string().describe("Two sentences: what the PR makes possible and how the pieces fit together"),
  steps: z.array(z.object({
    label: z.string().describe("One or two words naming the part of the system, e.g. Handler"),
    title: z.string().describe("What happens in this step, as a short sentence"),
    risk: z.enum(["low", "medium", "high"]),
    claims: z.array(z.object({
      text: z.string().describe("One factual sentence about how the code behaves"),
      path: z.string().describe("Repository path of the file that proves the sentence"),
      startLine: z.number(),
      endLine: z.number(),
      quote: z.string().describe("One line copied verbatim from the cited range"),
    })),
    checks: z.array(z.string()).describe("Questions the reviewer should answer in this step; things you could not prove from the code"),
  })),
});

export type WalkthroughOutput = z.infer<typeof WalkthroughSchema>;
export type Decision = "good" | "doubt" | "problem";

export interface SnippetLine { line: number; text: string }
export interface Claim { text: string; path: string; startLine: number; endLine: number; changed: boolean; snippet: SnippetLine[] }
export interface Step { label: string; title: string; risk: "low" | "medium" | "high"; claims: Claim[]; files: string[]; checks: string[] }

export interface WalkChatMessage { id: string; role: "user" | "assistant"; content: string }

export interface Walkthrough {
  key: string;
  headSha: string;
  createdAt: string;
  overview: string;
  steps: Step[];
  /** Changed files that no step cites, so nothing slips through unseen. */
  uncovered: string[];
  /** Claims or steps discarded because the code did not back them up. */
  dropped: number;
  decisions: Record<string, Decision>;
  conversations?: Record<string, WalkChatMessage[]>;
}

export function walkthroughQuestionPrompt(w: Walkthrough, step: number, question: string): string {
  if (!Number.isInteger(step) || step < 0 || step >= w.steps.length) throw new Error("Unknown walkthrough step");
  const history = w.conversations?.[String(step)] ?? [];
  return `Walkthrough overview:\n${w.overview}\n\nCurrent step:\n${JSON.stringify(w.steps[step])}\n\nPrevious conversation:\n${JSON.stringify(history.map(({ role, content }) => ({ role, content })))}\n\nReviewer's latest question:\n${question}`;
}

const MAX_SNIPPET = 12;
/** A shorter quote (a brace, an import) would "verify" almost any claim. */
const MIN_QUOTE = 6;
const squash = (s: string) => s.replace(/\s+/g, " ").trim();

/**
 * Turns the AI output into what the app shows. The code on screen is read from the files, never taken from the
 * AI, and a claim stays only when its line range exists and contains the quoted line.
 */
export function verifyWalkthrough(
  out: WalkthroughOutput, files: Map<string, string[]>, index: DiffIndex,
  meta: { key: string; headSha: string },
  why?: (reason: string) => void,
): Walkthrough {
  let dropped = 0;
  const steps: Step[] = [];
  for (const s of out.steps) {
    const claims: Claim[] = [];
    for (const c of s.claims) {
      const lines = files.get(c.path);
      let from = Math.round(c.startLine);
      let to = Math.round(c.endLine);
      const quote = squash(c.quote);
      const inRange = (a: number, z: number) => a >= 1 && z >= a && !!lines && z <= lines.length && squash(lines.slice(a - 1, z).join(" ")).includes(quote);
      if (quote.length < MIN_QUOTE) { why?.(`${c.path}: quote too short to prove anything: ${quote}`); dropped++; continue; }
      if (!lines) { why?.(`${c.path}: file not readable at the head commit`); dropped++; continue; }
      if (!inRange(from, to)) {
        // Models often miss the line numbers by a few; the quote itself is what is verified, so move the range to where it really is.
        const near = lines.map((l, i) => i + 1).filter((n) => squash(lines[n - 1]).includes(quote)).sort((x, y) => Math.abs(x - from) - Math.abs(y - from))[0];
        if (!near) { why?.(`${c.path}:${from}-${to}: quote not found: ${quote.slice(0, 80)}`); dropped++; continue; }
        from = to = near;
      }
      // Show at most MAX_SNIPPET lines, starting at the line that holds the quote.
      const hit = lines.findIndex((l, i) => i >= from - 1 && i < to && squash(l).includes(quote));
      const start = to - from + 1 <= MAX_SNIPPET ? from : Math.max(from, Math.min((hit < 0 ? from : hit + 1), to - MAX_SNIPPET + 1));
      const end = Math.min(to, start + MAX_SNIPPET - 1);
      claims.push({
        text: c.text, path: c.path, startLine: start, endLine: end, changed: index.has(c.path),
        snippet: lines.slice(start - 1, end).map((text, i) => ({ line: start + i, text })),
      });
    }
    if (!claims.length) { why?.(`step "${s.title}" dropped: no claim survived`); dropped++; continue; }
    steps.push({
      label: s.label, title: s.title, risk: s.risk, claims, checks: s.checks,
      files: [...new Set(claims.map((c) => c.path))],
    });
  }
  const cited = new Set(steps.flatMap((s) => s.files));
  return {
    ...meta, createdAt: new Date().toISOString(), overview: out.overview, steps, dropped, decisions: {},
    uncovered: [...index.keys()].filter((p) => !cited.has(p)),
  };
}

const file = (key: string, sha: string) => join(config.dataDir, "walkthroughs", `${key.replace(/[^\w.-]+/g, "_")}_${sha}.json`);

export async function loadWalkthrough(key: string, sha: string): Promise<Walkthrough | null> {
  try {
    return JSON.parse(await readFile(file(key, sha), "utf8")) as Walkthrough;
  } catch (e) {
    if ((e as NodeJS.ErrnoException).code !== "ENOENT") logWarn("walkthrough.load_failed", e, { pr: key, headSha: sha });
    return null;
  }
}

export async function saveWalkthrough(w: Walkthrough): Promise<void> {
  await mkdir(join(config.dataDir, "walkthroughs"), { recursive: true });
  const tmp = `${file(w.key, w.headSha)}.tmp`;
  await writeFile(tmp, JSON.stringify(w, null, 2));
  await rename(tmp, file(w.key, w.headSha));
}

export function clearDecisions(w: Walkthrough): void {
  w.decisions = {};
}

export function setDecision(w: Walkthrough, step: number, decision: Decision | null): void {
  if (!Number.isInteger(step) || step < 0 || step >= w.steps.length) throw new Error(`Unknown step ${step}`);
  if (decision) w.decisions[String(step)] = decision;
  else delete w.decisions[String(step)];
}
