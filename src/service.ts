import { randomUUID } from "node:crypto";
import { answerWalkthroughQuestion, ask, generateDraft, generateWalkthrough, polishComment, validateComment, suggestThreadReply, type Progress } from "./ai.js";
import { addManualComment, checkInline, deleteManualComment, emptyDraft, loadDraft, saveDraft, toDraft, withDraftLock, type Draft, type NewComment } from "./drafts.js";
import { fileDiff, indexDiff } from "./diff.js";
import { buildReviewPrompt } from "./prompt.js";
import { currentUser, getChecks, getDiff, getFile, getHeadSha, getInfo, getThreads, prKey, type PrRef } from "./prs.js";
import { clearDecisions, loadWalkthrough, saveWalkthrough, setDecision, verifyWalkthrough, walkthroughQuestionPrompt, type Decision, type WalkChatMessage, type Walkthrough } from "./walkthrough.js";
import { logWarn } from "./log.js";

const running = new Set<string>();

function once<T>(key: string, fn: () => Promise<T>): Promise<T> {
  if (running.has(key)) return Promise.reject(new Error("Already running for this PR"));
  running.add(key);
  return fn().finally(() => running.delete(key));
}

export async function loadPr(pr: PrRef) {
  const [info, diff, checks, threads, draft, me] = await Promise.all([
    getInfo(pr), getDiff(pr), getChecks(pr), getThreads(pr), loadDraft(prKey(pr)), currentUser(),
  ]);
  return { info, diff, checks, threads, draft, me, stale: !!draft && draft.headSha !== info.headRefOid };
}

function ciSummary(checks: { name: string; state: string }[]): string {
  if (!checks.length) return "no checks";
  const bad = checks.filter((c) => !["SUCCESS", "SKIPPED", "NEUTRAL"].includes(c.state.toUpperCase()));
  return bad.length ? bad.map((c) => `${c.name}: ${c.state}`).join(", ") : "passing";
}

export function startReview(pr: PrRef, onProgress?: Progress, relatedPrs: PrRef[] = []): Promise<Draft> {
  return once(prKey(pr), async () => {
    onProgress?.({ type: "status", text: "Loading PR" });
    const { info, diff, checks, threads, me } = await loadPr(pr);
    const uniqueRelated = [...new Map(relatedPrs.filter((related) => prKey(related) !== prKey(pr))
      .map((related) => [prKey(related), related])).values()].slice(0, 10);
    const relatedPullRequests = await Promise.all(uniqueRelated.map(async (related) => {
      const [relatedInfo, relatedDiff] = await Promise.all([getInfo(related), getDiff(related)]);
      return { repo: `${related.owner}/${related.repo}`, number: related.number, title: relatedInfo.title, diff: relatedDiff };
    }));
    const discussion = [
      ...info.comments.map((c) => `- ${c.author.login}: ${c.body}`),
      ...info.reviews.filter((r) => r.body).map((r) => `- ${r.author.login} (${r.state}): ${r.body}`),
      ...threads.map(
        (t) => `- thread ${t.isResolved ? "[resolved]" : "[open]"} ${t.path}:${t.line ?? "?"}\n` +
          t.comments.map((c) => `    ${c.author}: ${c.body}`).join("\n"),
      ),
    ].join("\n");
    const mine = threads.filter((t) => t.comments[0]?.author === me && !t.isResolved);
    const reReview = mine.length
      ? `The user left ${mine.length} unresolved thread(s) earlier. Check in the diff whether each was addressed and mention it in the summary.`
      : undefined;
    const prompt = buildReviewPrompt({
      title: info.title, body: info.body, author: info.author.login, headSha: info.headRefOid,
      ci: ciSummary(checks), discussion, diff, relatedPullRequests, reReview,
    });
    onProgress?.({ type: "status", text: "Reviewing" });
    const { sessionId, output } = await generateDraft(pr, info.headRefOid, prompt, onProgress);
    const draft = toDraft(prKey(pr), info.headRefOid, sessionId, output, diff);
    return withDraftLock(prKey(pr), async () => {
      const previous = await loadDraft(prKey(pr));
      const index = indexDiff(diff);
      for (const c of previous?.comments.filter((x) => x.manual) ?? []) {
        c.headSha ??= previous?.headSha;
        c.invalid = checkInline(index, c);
        draft.comments.push(c);
      }
      await saveDraft(draft);
      return draft;
    });
  });
}

export async function addComment(pr: PrRef, input: NewComment): Promise<Draft> {
  const key = prKey(pr);
  const [info, diff] = await Promise.all([getInfo(pr), getDiff(pr)]);
  if (input.scope !== "general" && ((input.headSha && input.headSha !== info.headRefOid) || await getHeadSha(pr) !== info.headRefOid)) {
    throw new Error("The PR changed since you opened the diff. Refresh it before adding this comment.");
  }
  return withDraftLock(key, async () => {
    const existing = await loadDraft(key);
    const draft = existing ?? emptyDraft(key, info.headRefOid);
    const comment = addManualComment(draft, input, diff);
    if (input.scope !== "general") comment.headSha = info.headRefOid;
    await saveDraft(draft);
    return draft;
  });
}

export async function removeComment(pr: PrRef, id: string): Promise<Draft> {
  return withDraftLock(prKey(pr), async () => {
    const draft = await loadDraft(prKey(pr));
    if (!draft) throw new Error("No draft");
    deleteManualComment(draft, id);
    await saveDraft(draft);
    return draft;
  });
}

export function askQuestion(pr: PrRef, question: string, commentId?: string, onProgress?: Progress): Promise<Draft> {
  return once(`${prKey(pr)}:ask`, async () => {
    const draft = await loadDraft(prKey(pr));
    if (!draft?.sessionId) throw new Error("No AI review for this PR yet; run a review first");
    const comment = commentId ? draft.comments.find((c) => c.id === commentId) : undefined;
    if (commentId && !comment) throw new Error(`Unknown comment ${commentId}`);
    const prompt = comment
      ? `Question about this proposed comment (${comment.path}:${comment.line}, ${comment.severity}):\n"""\n${comment.body}\n"""\n\n${question}`
      : question;
    const now = () => new Date().toISOString();
    const asked = now();
    const answer = await ask(pr, draft.headSha, draft.sessionId, prompt, onProgress);
    // The answer takes a while; reload so comments accepted or edited meanwhile are kept.
    return withDraftLock(prKey(pr), async () => {
      const latest = (await loadDraft(prKey(pr))) ?? draft;
      latest.chat.push({ role: "user", content: question, commentId, at: asked }, { role: "assistant", content: answer, commentId, at: now() });
      await saveDraft(latest);
      return latest;
    });
  });
}

export interface PolishInput {
  path?: string;
  line?: number;
  scope?: "inline" | "general";
  startLine?: number | null;
  side?: "LEFT" | "RIGHT";
  body: string;
  suggestion?: string;
}

async function commentPrompt(pr: PrRef, input: PolishInput) {
  const body = String(input.body ?? "").trim();
  if (!body) throw new Error("Write a comment first");
  const general = input.scope === "general";
  const path = String(input.path ?? "").trim();
  const line = Number(input.line ?? 0);
  if (!general && (!path || !Number.isInteger(line) || line < 1)) throw new Error("A file and a line are required");
  const [info, diff] = await Promise.all([getInfo(pr), getDiff(pr)]);
  const first = !general && input.startLine && input.startLine < line ? input.startLine : line;
  const section = general ? diff : fileDiff(diff, path);
  const location = general
    ? "Scope: general comment on the whole PR; it is not attached to a file or line."
    : `File: ${path}
Selected lines: ${first === line ? line : `${first}-${line}`} (${input.side === "LEFT" ? "old file" : "new file"})`;
  const prompt = `PR: ${info.title}
${location}

${general ? "PR diff" : "Diff of this file"}:
\`\`\`diff
${section.slice(0, 60_000) || (general ? "(empty diff)" : "(file not in the diff)")}
\`\`\`

The reviewer's comment:
${body}
${!general && input.side !== "LEFT" && input.suggestion?.trim() ? `\nTheir suggested replacement for the selected lines:\n${input.suggestion}` : ""}`;
  return { prompt, headSha: info.headRefOid };
}

/** Rewrites the user's own comment per the rules, and may propose a code suggestion for the selected lines. */
export async function polish(pr: PrRef, input: PolishInput) {
  const { prompt, headSha } = await commentPrompt(pr, input);
  const out = await polishComment(pr, headSha, prompt);
  // A suggestion replaces lines that stay in the file, so it makes no sense on removed (old-side) lines.
  return input.scope === "general" || input.side === "LEFT" ? { ...out, suggestion: null } : out;
}

/** Checks the user's comment against the real code before they post it. */
export async function validate(pr: PrRef, input: PolishInput) {
  const { prompt, headSha } = await commentPrompt(pr, input);
  return validateComment(pr, headSha, prompt);
}

/** AI suggestion for answering the newest replies in one of the reviewer's threads. */
export async function suggestReply(pr: PrRef, threadId: string) {
  const [info, diff, threads, me] = await Promise.all([getInfo(pr), getDiff(pr), getThreads(pr), currentUser()]);
  const t = threads.find((x) => x.id === threadId);
  if (!t) throw new Error("Thread not found");
  const convo = t.comments.map((c) => `${c.author === me ? "REVIEWER (you are writing for them)" : `AUTHOR/OTHER ${c.author}`} [${c.createdAt}]:\n${c.body}`).join("\n\n");
  const prompt = `PR: ${info.title}
File: ${t.path}${t.line ? `:${t.line}` : ""}${t.isOutdated ? " (outdated: the code moved since the comment)" : ""}

Diff of this file:
\`\`\`diff
${fileDiff(diff, t.path).slice(0, 40_000) || "(file not in the diff)"}
\`\`\`

Thread conversation, oldest first:
${convo}

Write the reviewer's next reply.`;
  return suggestThreadReply(pr, info.headRefOid, prompt);
}

export async function getWalkthrough(pr: PrRef): Promise<Walkthrough | null> {
  return loadWalkthrough(prKey(pr), (await getInfo(pr)).headRefOid);
}

const walkthroughLock = (pr: PrRef) => `walkthrough:${prKey(pr)}`;

export function askWalkthrough(pr: PrRef, step: number, headSha: string, createdAt: string, question: string,
  answerQuestion = answerWalkthroughQuestion): Promise<WalkChatMessage[]> {
  return once(`${walkthroughLock(pr)}:ask:${step}`, async () => {
    const w = await getWalkthrough(pr);
    if (!w || w.headSha !== headSha || w.createdAt !== createdAt) throw new Error("The walkthrough has changed. Reload it before asking.");
    const prompt = walkthroughQuestionPrompt(w, step, question);
    const answer = await answerQuestion(pr, w.headSha, prompt);
    return withDraftLock(walkthroughLock(pr), async () => {
      const current = await getWalkthrough(pr);
      if (!current || current.headSha !== headSha || current.createdAt !== createdAt) throw new Error("The walkthrough changed while the AI was answering. Ask again on the current walkthrough.");
      const conversation = current.conversations?.[String(step)] ?? [];
      conversation.push(
        { id: randomUUID(), role: "user", content: question },
        { id: randomUUID(), role: "assistant", content: answer },
      );
      current.conversations ??= {};
      current.conversations[String(step)] = conversation;
      await saveWalkthrough(current);
      return conversation;
    });
  });
}

/** Asks the AI for the walkthrough, then checks every cited line against the real files before keeping it. */
export function startWalkthrough(pr: PrRef, onProgress?: Progress): Promise<Walkthrough> {
  return once(`${prKey(pr)}:walkthrough`, async () => {
    onProgress?.({ type: "status", text: "Loading PR" });
    const [info, diff] = await Promise.all([getInfo(pr), getDiff(pr)]);
    const index = indexDiff(diff);
    const prompt = `Prepare the walkthrough of this pull request.

Title: ${info.title}
Author: ${info.author.login}
Head: ${info.headRefOid}

Description:
${info.body || "(empty)"}

Changed files:
${[...index.keys()].join("\n")}

Diff:
${diff.length > 400_000 ? `${diff.slice(0, 400_000)}\n[diff truncated]` : diff}`;
    // The model sometimes answers with empty placeholder steps; one more try usually fixes it.
    for (let attempt = 1; ; attempt++) {
      onProgress?.({ type: "status", text: attempt > 1 ? "Trying again" : "Writing the walkthrough" });
      const out = await generateWalkthrough(pr, info.headRefOid, prompt, onProgress);
      onProgress?.({ type: "status", text: "Checking the references" });
      const paths = [...new Set(out.steps.flatMap((s) => s.claims.map((c) => c.path)))];
      const files = new Map<string, string[]>();
      await Promise.all(paths.map(async (p) => {
        try { files.set(p, (await getFile(pr, p, info.headRefOid)).split("\n")); }
        catch (e) { logWarn("walkthrough.file_read_failed", e, { pr: prKey(pr), path: p, headSha: info.headRefOid }); }
      }));
      const reasons: string[] = [];
      const w = verifyWalkthrough(out, files, index, { key: prKey(pr), headSha: info.headRefOid }, (r) => reasons.push(r));
      if (reasons.length) logWarn("walkthrough.references_dropped", undefined, {
        pr: prKey(pr), attempt, stepsKept: w.steps.length, reasons: reasons.length,
      });
      if (w.steps.length) {
        await withDraftLock(walkthroughLock(pr), () => saveWalkthrough(w));
        return w;
      }
      if (attempt === 2) throw new Error("The AI could not back its walkthrough with the code. Try again.");
    }
  });
}

export async function clearStepDecisions(pr: PrRef): Promise<Walkthrough> {
  return withDraftLock(walkthroughLock(pr), async () => {
    const w = await getWalkthrough(pr);
    if (!w) throw new Error("No walkthrough for this commit");
    clearDecisions(w);
    await saveWalkthrough(w);
    return w;
  });
}

export async function decideStep(pr: PrRef, step: number, decision: Decision | null): Promise<Walkthrough> {
  return withDraftLock(walkthroughLock(pr), async () => {
    const w = await getWalkthrough(pr);
    if (!w) throw new Error("No walkthrough for this commit");
    setDecision(w, step, decision);
    await saveWalkthrough(w);
    return w;
  });
}
