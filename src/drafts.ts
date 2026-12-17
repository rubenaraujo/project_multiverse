import { mkdir, readFile, readdir, rename, unlink, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import { config } from "./config.js";
import type { DraftOutput } from "./prompt.js";
import { indexDiff, isLineInDiff } from "./diff.js";
import { logError, logWarn } from "./log.js";

export type CommentStatus = "pending" | "accepted" | "dropped" | "posted";

export interface DraftComment {
  id: string;
  title: string;
  path: string;
  line: number;
  scope?: "inline" | "general";
  startLine?: number;
  side: "LEFT" | "RIGHT";
  severity: "blocker" | "optional";
  body: string;
  suggestion?: string;
  status: CommentStatus;
  edited: boolean;
  /** Written by the user, not proposed by the AI. Kept when the review is re-run. */
  manual?: boolean;
  /** Commit whose diff was used to place this comment; older drafts use the draft head. */
  headSha?: string;
  /** Set when the line is not part of the diff; such a comment cannot be posted inline. */
  invalid?: string;
}

export interface ChatMessage {
  role: "user" | "assistant";
  content: string;
  commentId?: string;
  at: string;
}

export interface Draft {
  key: string;
  headSha: string;
  sessionId: string;
  createdAt: string;
  summary: string;
  recommendation: DraftOutput["recommendation"];
  /** AI-proposed GitHub review body, distinct from the private assessment summary. */
  reviewMessage?: string;
  considered: number;
  dropped: number;
  skimmed: string[];
  comments: DraftComment[];
  chat: ChatMessage[];
  /** Signatures of AI comments the user dropped, carried across review reruns. */
  suppressedComments: string[];
  /** When a review was last posted to GitHub from this draft. */
  submittedAt?: string;
}

const file = (key: string) => join(config.dataDir, "drafts", `${key.replace(/[^\w.-]+/g, "_")}.json`);

export async function loadDraft(key: string): Promise<Draft | null> {
  try {
    return JSON.parse(await readFile(file(key), "utf8")) as Draft;
  } catch (e) {
    if ((e as NodeJS.ErrnoException).code !== "ENOENT") logError("draft.load_failed", e, { draft: key });
    return null;
  }
}

const locks = new Map<string, Promise<unknown>>();

/** Runs read-modify-write work on one draft after any earlier work on it, so edits made meanwhile are never overwritten with a stale copy. */
export function withDraftLock<T>(key: string, fn: () => Promise<T>): Promise<T> {
  const next = (locks.get(key) ?? Promise.resolve()).catch(() => {}).then(fn);
  locks.set(key, next);
  void next.then(() => {}, () => {}).then(() => { if (locks.get(key) === next) locks.delete(key); });
  return next;
}

export async function saveDraft(d: Draft): Promise<void> {
  await mkdir(join(config.dataDir, "drafts"), { recursive: true });
  const tmp = `${file(d.key)}.${randomUUID()}.tmp`;
  await writeFile(tmp, JSON.stringify(d, null, 2));
  await rename(tmp, file(d.key));
}

export function toDraft(key: string, headSha: string, sessionId: string, out: DraftOutput, diff: string): Draft {
  const index = indexDiff(diff);
  const comments: DraftComment[] = out.comments.map((c) => {
    const inDiff = isLineInDiff(index, c.path, c.line, c.side) &&
      (c.startLine == null || isLineInDiff(index, c.path, c.startLine, c.side));
    return {
      id: randomUUID(), title: c.title, path: c.path, line: c.line, startLine: c.startLine ?? undefined, side: c.side,
      severity: c.severity, body: c.body, suggestion: c.suggestion ?? undefined, status: "pending", edited: false,
      ...(inDiff ? {} : { invalid: `${c.path}:${c.line} is not part of the PR diff` }),
    };
  });
  return {
    key, headSha, sessionId, createdAt: new Date().toISOString(), summary: out.summary,
    recommendation: out.recommendation, reviewMessage: out.reviewMessage?.trim() || undefined,
    considered: out.considered, dropped: out.dropped, skimmed: out.skimmed,
    comments, chat: [], suppressedComments: [],
  };
}

function commentSignature(c: Pick<DraftComment, "path" | "title" | "body">): string {
  const normalize = (s: string) => s.trim().replace(/\s+/g, " ");
  return JSON.stringify([c.path.trim(), normalize(c.title).toLowerCase(), normalize(c.body)]);
}

/** Removes previously dropped AI findings while retaining their signatures for subsequent reruns. */
export function suppressDroppedComments(draft: Draft, previous: Draft | null): Draft {
  const suppressed = new Set(previous?.suppressedComments ?? []);
  for (const comment of previous?.comments ?? []) {
    if (comment.status === "dropped" && !comment.manual) suppressed.add(commentSignature(comment));
  }
  draft.suppressedComments = [...suppressed];
  draft.comments = draft.comments.filter((comment) => comment.manual || !suppressed.has(commentSignature(comment)));
  return draft;
}

export type CommentPatch = Partial<Pick<DraftComment, "status" | "body" | "suggestion" | "severity">>;

export function patchComment(d: Draft, id: string, patch: CommentPatch): DraftComment {
  const c = d.comments.find((x) => x.id === id);
  if (!c) throw new Error(`Unknown comment ${id}`);
  if (c.status === "posted") throw new Error("This comment was already posted to GitHub");
  if (patch.status === "posted") throw new Error("Comments become posted only by submitting");
  if (patch.status && !["pending", "accepted", "dropped"].includes(patch.status)) throw new Error(`Bad status ${patch.status}`);
  if (patch.severity && !["blocker", "optional"].includes(patch.severity)) throw new Error(`Bad severity ${patch.severity}`);
  if (patch.status) c.status = patch.status;
  if (patch.severity) c.severity = patch.severity;
  if (patch.body !== undefined && patch.body !== c.body) {
    c.body = patch.body;
    c.edited = true;
  }
  if ("suggestion" in patch && patch.suggestion !== c.suggestion) {
    c.suggestion = patch.suggestion || undefined;
    c.edited = true;
  }
  return c;
}

export interface DraftInfo {
  key: string;
  headSha: string;
  createdAt: string;
  comments: number;
  accepted: number;
  posted: number;
}

/** Light summary of every saved draft, so the list can show which PRs already have a review. */
export async function listDrafts(): Promise<DraftInfo[]> {
  const dir = join(config.dataDir, "drafts");
  let names: string[];
  try { names = await readdir(dir); }
  catch (e) {
    if ((e as NodeJS.ErrnoException).code === "ENOENT") return [];
    logError("draft.list_failed", e);
    return [];
  }
  const out: DraftInfo[] = [];
  for (const n of names) {
    if (!n.endsWith(".json")) continue;
    try {
      const d = JSON.parse(await readFile(join(dir, n), "utf8")) as Draft;
      out.push({
        key: d.key, headSha: d.headSha, createdAt: d.createdAt, comments: d.comments.length,
        accepted: d.comments.filter((c) => c.status === "accepted").length,
        posted: d.comments.filter((c) => c.status === "posted").length,
      });
    } catch (e) {
      logWarn("draft.list_entry_unreadable", e, { file: n });
    }
  }
  return out;
}

export interface NewComment {
  path?: string;
  line?: number;
  scope?: "inline" | "general";
  /** First line of a multi-line range; omit for a single line. */
  startLine?: number | null;
  side?: "LEFT" | "RIGHT";
  body: string;
  suggestion?: string;
  severity?: "blocker" | "optional";
  title?: string;
  headSha?: string;
}

export function emptyDraft(key: string, headSha: string): Draft {
  return {
    key, headSha, sessionId: "", createdAt: new Date().toISOString(), summary: "", recommendation: "comment",
    considered: 0, dropped: 0, skimmed: [], comments: [], chat: [], suppressedComments: [],
  };
}

export function checkInline(index: ReturnType<typeof indexDiff>, c: Pick<DraftComment, "path" | "line" | "startLine" | "side">): string | undefined {
  const ok = isLineInDiff(index, c.path, c.line, c.side) && (c.startLine == null || isLineInDiff(index, c.path, c.startLine, c.side));
  return ok ? undefined : `${c.path}:${c.line} is not part of the PR diff`;
}

export function addManualComment(d: Draft, input: NewComment, diff: string): DraftComment {
  const body = String(input.body ?? "").trim();
  const path = String(input.path ?? "").trim();
  const line = Number(input.line);
  const general = input.scope === "general";
  if (!body) throw new Error("Comment text is required");
  if (!general && (!path || !Number.isInteger(line) || line < 1)) throw new Error("A file and a line are required");
  const start = input.startLine == null ? undefined : Number(input.startLine);
  if (!general && start !== undefined && (!Number.isInteger(start) || start < 1 || start > line)) {
    throw new Error("The first line of the range must be at or before the last line");
  }
  const c: DraftComment = {
    id: randomUUID(), title: input.title?.trim() || body.split("\n")[0].slice(0, 80),
    path: general ? "" : path, line: general ? 0 : line,
    ...(general ? { scope: "general" as const } : start !== undefined && start !== line ? { startLine: start } : {}),
    side: general || input.side !== "LEFT" ? "RIGHT" : "LEFT",
    severity: !general && input.severity === "blocker" ? "blocker" : "optional",
    body, suggestion: general || input.side === "LEFT" ? undefined : input.suggestion?.trim() || undefined,
    status: "accepted", edited: false, manual: true,
  };
  if (!general) {
    const invalid = checkInline(indexDiff(diff), c);
    if (invalid) c.invalid = invalid;
  }
  d.comments.push(c);
  return c;
}

export function deleteManualComment(d: Draft, id: string): void {
  const i = d.comments.findIndex((x) => x.id === id);
  if (i < 0) throw new Error(`Unknown comment ${id}`);
  if (d.comments[i].status === "posted") throw new Error("This comment was already posted to GitHub");
  if (!d.comments[i].manual) throw new Error("Only your own comments can be deleted; drop AI comments instead");
  d.comments.splice(i, 1);
}

/** Throws away the AI part of a draft (comments, summary, chat). Manual comments survive; with none left the draft is deleted. */
export async function discardAiReview(key: string): Promise<Draft | null> {
  const d = await loadDraft(key);
  if (!d) return null;
  const manual = d.comments.filter((c) => c.manual);
  if (!manual.length) {
    try { await unlink(file(key)); }
    catch (e) {
      if ((e as NodeJS.ErrnoException).code !== "ENOENT") throw e;
    }
    return null;
  }
  const kept: Draft = { ...d, sessionId: "", summary: "", reviewMessage: undefined, considered: 0, dropped: 0, skimmed: [], comments: manual, chat: [], suppressedComments: [] };
  await saveDraft(kept);
  return kept;
}
