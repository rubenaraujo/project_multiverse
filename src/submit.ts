import { writeFile, mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { loadSettings } from "./settings.js";
import { gh, graphql } from "./gh.js";
import { getHeadSha, slug, type PrRef } from "./prs.js";
import { saveDraft, type Draft, type DraftComment } from "./drafts.js";

export type ReviewEvent = "COMMENT" | "APPROVE" | "REQUEST_CHANGES";

export interface SubmitRequest {
  event?: ReviewEvent;
  body?: string;
  resolveThreadIds?: string[];
  dryRun?: boolean;
}

export function commentText(c: DraftComment): string {
  return c.suggestion ? `${c.body}\n\n\`\`\`suggestion\n${c.suggestion}\n\`\`\`` : c.body;
}

/** Build the single-review payload: valid comments go inline, invalid ones go into the review body. */
export function buildPayload(draft: Draft, req: SubmitRequest) {
  const accepted = draft.comments.filter((c) => c.status === "accepted");
  const general = accepted.filter((c) => c.scope === "general");
  const inline = accepted.filter((c) => c.scope !== "general" && !c.invalid);
  const outside = accepted.filter((c) => c.scope !== "general" && c.invalid);
  const parts = [req.body?.trim(), ...general.map(commentText), ...outside.map((c) => `\`${c.path}:${c.line}\` - ${commentText(c)}`)].filter(Boolean);
  const event = req.event ?? "COMMENT";
  let body = parts.join("\n\n");
  if (event === "REQUEST_CHANGES" && !body) {
    if (inline.length === 0) throw new Error("REQUEST_CHANGES needs a body or comments");
    body = "Requesting changes, see the inline comments.";
  }
  return build(draft, event, body, inline);
}

function build(draft: Draft, event: ReviewEvent, body: string, inline: DraftComment[]) {
  return {
    commit_id: inline[0]?.headSha ?? draft.headSha,
    event,
    body,
    comments: inline.map((c) => ({
      path: c.path, line: c.line, side: c.side,
      ...(c.startLine !== undefined && c.startLine !== c.line ? { start_line: c.startLine, start_side: c.side } : {}),
      body: commentText(c),
    })),
  };
}

export interface SubmitResult {
  dryRun: boolean;
  payload: ReturnType<typeof buildPayload>;
  resolved: string[];
}

export async function submit(pr: PrRef, draft: Draft, req: SubmitRequest): Promise<SubmitResult> {
  const payload = buildPayload(draft, req);
  const resolveIds = req.resolveThreadIds ?? [];
  if (!payload.comments.length && !payload.body && payload.event === "COMMENT" && !resolveIds.length) {
    throw new Error("Nothing to submit");
  }
  const dryRun = req.dryRun ?? !(await loadSettings()).allowPosting;
  if (dryRun) return { dryRun, payload, resolved: [] };

  const head = await getHeadSha(pr);
  // Without inline comments nothing depends on the draft's lines, so the review is simply made on the current head.
  if (!payload.comments.length) payload.commit_id = head;
  else if (draft.comments.some((c) => c.status === "accepted" && c.scope !== "general" && !c.invalid && (c.headSha ?? draft.headSha) !== head)) {
    throw new Error("The PR changed while reviewing. Drop outdated inline comments before submitting.");
  }
  else payload.commit_id = head;
  let postedReview = false;
  if (payload.comments.length || payload.body || payload.event !== "COMMENT") {
    const dir = await mkdtemp(join(tmpdir(), "pr-review-"));
    try {
      const f = join(dir, "review.json");
      await writeFile(f, JSON.stringify(payload));
      await gh(["api", "--include", "--method", "POST", `repos/${slug(pr)}/pulls/${pr.number}/reviews`, "--input", f]);
      postedReview = true;
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  }
  // Posted comments are never sent again, even if the user submits another review from this draft.
  for (const c of draft.comments) if (c.status === "accepted") c.status = "posted";
  if (postedReview) draft.reviewMessage = undefined;
  // A draft made only to submit (no AI review, no comments) is not kept, so the PR still counts as not reviewed by the app.
  if (draft.sessionId || draft.comments.length) {
    draft.submittedAt = new Date().toISOString();
    await saveDraft(draft);
  }
  // Threads are resolved after the review is safely posted and recorded, so a failure here never causes a second post.
  const resolved: string[] = [];
  const failed: string[] = [];
  for (const id of resolveIds) {
    try {
      await graphql(`mutation($id: ID!) { resolveReviewThread(input: {threadId: $id}) { thread { id } } }`, { id });
      resolved.push(id);
    } catch (e) {
      failed.push(e instanceof Error ? e.message : String(e));
    }
  }
  if (failed.length) throw new Error(`The review was posted, but ${failed.length} of ${resolveIds.length} threads could not be resolved: ${failed[0]}`);
  return { dryRun, payload, resolved };
}
