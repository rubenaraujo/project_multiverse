import { CopilotClient, approveAll, defineTool, type CopilotSession } from "@github/copilot-sdk";
import { z } from "zod";
import { WalkthroughSchema, type WalkthroughOutput } from "./walkthrough.js";
import { mkdir } from "node:fs/promises";
import { join } from "node:path";
import { config } from "./config.js";
import { getFile, prKey, slug, type PrRef } from "./prs.js";
import { effectiveSettings, loadSettings } from "./settings.js";
import { assertReviewMessage, DraftSchema, PolishSchema, ReplySchema, buildPolishSystemPrompt, buildValidateSystemPrompt, buildWalkChatSystemPrompt, ValidateSchema, type ValidateOutput, buildReplySystemPrompt, buildSystemPrompt, buildWalkthroughSystemPrompt, type DraftOutput, type PolishOutput, type ReplyOutput } from "./prompt.js";
import { logWarn } from "./log.js";

// An old CLI path inherited from the environment breaks the SDK protocol handshake; use the SDK's own runtime.
if (process.env.PR_REVIEW_USE_ENV_CLI !== "1") delete process.env.COPILOT_CLI_PATH;

let client: CopilotClient | undefined;
const sessions = new Map<string, CopilotSession>();

function getClient() {
  return (client ??= new CopilotClient());
}

export async function listModels(): Promise<{ id: string; name: string; cost?: number }[]> {
  const c = getClient();
  await c.start();
  const models = await c.listModels();
  return models.map((m: any) => ({ id: m.id, name: m.name ?? m.id, cost: m.billing?.tokenPrices?.outputPrice ?? m.billing?.multiplier }));
}

export async function copilotAuth(): Promise<{ isAuthenticated: boolean; login?: string; host?: string; authType?: string; statusMessage?: string }> {
  try {
    const c = getClient();
    await c.start();
    return await c.getAuthStatus();
  } catch (e) {
    logWarn("ai.auth_status_failed", e);
    return { isAuthenticated: false, statusMessage: e instanceof Error ? e.message : String(e) };
  }
}

/** Signs the current Copilot account out (removes its stored credentials). */
export async function copilotLogout(): Promise<void> {
  const c = getClient();
  await c.start();
  await c.rpc.account.logout({});
}

export async function stopAi() {
  await client?.stop();
  client = undefined;
  sessions.clear();
}

async function deleteSession(c: CopilotClient, sessionId: string): Promise<void> {
  try { await c.deleteSession(sessionId); }
  catch (e) { logWarn("ai.session_cleanup_failed", e, { sessionId }); }
}

function sessionConfig(pr: PrRef, headSha: string, systemPrompt: string, workingDirectory: string, model: string, numbered = false) {
  const getFileTool = defineTool("get_file", {
    description: "Read a file of the PR repository at the PR head commit. Use it to see context around the diff.",
    parameters: z.object({ path: z.string().describe("Repository-relative path") }),
    skipPermission: true,
    handler: async ({ path }) => {
      let text = await getFile(pr, path, headSha);
      if (numbered) text = text.split("\n").map((l, i) => `${i + 1}\t${l}`).join("\n");
      return text.length > 200_000 ? `${text.slice(0, 200_000)}\n[truncated]` : text;
    },
  });
  return {
    model,
    workingDirectory,
    systemMessage: { mode: "append" as const, content: systemPrompt },
    tools: [getFileTool],
    // Review only: no shell, no file edits, only our read-only custom tool.
    availableTools: ["custom:*"],
    onPermissionRequest: approveAll,
  };
}

const modelFor = async (pr: PrRef) => effectiveSettings(slug(pr), await loadSettings()).model;

/** Rewrite, check and reply drafting can run on a cheaper, faster model than the review. */
const writingModelFor = async (pr: PrRef) => {
  const s = effectiveSettings(slug(pr), await loadSettings());
  return s.writingModel && s.writingModel !== "same" ? s.writingModel : s.model;
};

async function workDir(pr: PrRef) {
  const dir = join(config.dataDir, "work", prKey(pr).replace(/[^\w.-]+/g, "_"));
  await mkdir(dir, { recursive: true });
  return dir;
}

export interface Progress {
  (event: { type: "delta" | "tool" | "status"; text: string }): void;
}

function attachProgress(session: CopilotSession, onProgress?: Progress) {
  if (!onProgress) return () => {};
  return session.on((e: any) => {
    if (e.type === "assistant.message_delta") onProgress({ type: "delta", text: e.data.deltaContent });
    else if (e.type === "tool.execution_start") onProgress({ type: "tool", text: `${e.data.toolName} ${JSON.stringify(e.data.arguments ?? {})}` });
  });
}

const REVIEW_TIMEOUT = 10 * 60_000;
const reviewing = new Map<string, CopilotSession>();

/** Stops the AI review that is running for this PR. Returns false when none is running. */
export async function cancelReview(pr: PrRef): Promise<boolean> {
  const s = reviewing.get(prKey(pr));
  if (!s) return false;
  await s.abort();
  return true;
}

export async function generateDraft(
  pr: PrRef, headSha: string, prompt: string, onProgress?: Progress,
): Promise<{ sessionId: string; output: DraftOutput }> {
  const session = await getClient().createSession(
    sessionConfig(pr, headSha, await buildSystemPrompt(slug(pr)), await workDir(pr), await modelFor(pr)) as any,
  );
  sessions.set(session.sessionId, session);
  reviewing.set(prKey(pr), session);
  const off = attachProgress(session, onProgress);
  try {
    const output = await session.sendAndWait({ prompt }, DraftSchema, REVIEW_TIMEOUT);
    const raw = DraftSchema.parse(output);
    let parsed: DraftOutput;
    try {
      parsed = assertReviewMessage(raw);
    } catch {
      const fallback = raw.summary.trim();
      parsed = assertReviewMessage(fallback ? { ...raw, reviewMessage: fallback } : raw);
    }
    // The schema cannot constrain integers (the API rejects min/max), so normalise here.
    for (const c of parsed.comments) { c.line = Math.round(c.line); if (c.startLine != null) c.startLine = Math.round(c.startLine); }
    parsed.considered = Math.round(parsed.considered);
    parsed.dropped = Math.round(parsed.dropped);
    return { sessionId: session.sessionId, output: parsed };
  } catch (e) {
    // No draft will point at this session, so do not leave it running or remembered.
    sessions.delete(session.sessionId);
    try { await session.abort(); }
    catch (cleanupError) { logWarn("ai.session_abort_failed", cleanupError, { sessionId: session.sessionId }); }
    throw e;
  } finally {
    off();
    reviewing.delete(prKey(pr));
  }
}

async function getSession(pr: PrRef, headSha: string, sessionId: string): Promise<CopilotSession> {
  const live = sessions.get(sessionId);
  if (live) return live;
  const resumed = await getClient().resumeSession(
    sessionId,
    sessionConfig(pr, headSha, await buildSystemPrompt(slug(pr)), await workDir(pr), await modelFor(pr)) as any,
  );
  sessions.set(sessionId, resumed);
  return resumed;
}

export async function ask(
  pr: PrRef, headSha: string, sessionId: string, question: string, onProgress?: Progress,
): Promise<string> {
  const session = await getSession(pr, headSha, sessionId);
  const off = attachProgress(session, onProgress);
  try {
    const res = await session.sendAndWait({ prompt: question }, 5 * 60_000);
    return res?.data.content ?? "";
  } finally {
    off();
  }
}

/** One-shot rewrite of a user-written comment. Uses a throwaway session so it never touches the review chat. */
export async function polishComment(pr: PrRef, headSha: string, prompt: string): Promise<PolishOutput> {
  const c = getClient();
  const session = await c.createSession(
    sessionConfig(pr, headSha, await buildPolishSystemPrompt(slug(pr)), await workDir(pr), await writingModelFor(pr)) as any,
  );
  try {
    return PolishSchema.parse(await session.sendAndWait({ prompt }, PolishSchema, 3 * 60_000));
  } finally {
    await deleteSession(c, session.sessionId);
  }
}

/** One-shot check of a user-written comment against the code, in a throwaway session. */
export async function validateComment(pr: PrRef, headSha: string, prompt: string): Promise<ValidateOutput> {
  const c = getClient();
  const session = await c.createSession(
    sessionConfig(pr, headSha, await buildValidateSystemPrompt(slug(pr)), await workDir(pr), await writingModelFor(pr)) as any,
  );
  try {
    return ValidateSchema.parse(await session.sendAndWait({ prompt }, ValidateSchema, 3 * 60_000));
  } finally {
    await deleteSession(c, session.sessionId);
  }
}

export async function answerWalkthroughQuestion(pr: PrRef, headSha: string, prompt: string): Promise<string> {
  const c = getClient();
  const session = await c.createSession(
    sessionConfig(pr, headSha, await buildWalkChatSystemPrompt(slug(pr)), await workDir(pr), await writingModelFor(pr), true) as any,
  );
  try {
    const response = await session.sendAndWait({ prompt }, 3 * 60_000);
    const answer = response?.data.content?.trim();
    if (!answer) throw new Error("The AI returned an empty answer. Try again.");
    return answer;
  } finally {
    await deleteSession(c, session.sessionId);
  }
}

/** One-shot suggestion for answering the author in a review thread, in a throwaway session. */
export async function suggestThreadReply(pr: PrRef, headSha: string, prompt: string): Promise<ReplyOutput> {
  const c = getClient();
  const session = await c.createSession(
    sessionConfig(pr, headSha, await buildReplySystemPrompt(slug(pr)), await workDir(pr), await writingModelFor(pr)) as any,
  );
  try {
    const out = ReplySchema.parse(await session.sendAndWait({ prompt }, ReplySchema, 3 * 60_000));
    return out;
  } finally {
    await deleteSession(c, session.sessionId);
  }
}

/** One-shot walkthrough of the PR in a throwaway session; the model reads files through get_file. */
export async function generateWalkthrough(pr: PrRef, headSha: string, prompt: string, onProgress?: Progress): Promise<WalkthroughOutput> {
  const c = getClient();
  const session = await c.createSession(
    sessionConfig(pr, headSha, buildWalkthroughSystemPrompt(), await workDir(pr), await modelFor(pr), true) as any,
  );
  const off = attachProgress(session, onProgress);
  try {
    return WalkthroughSchema.parse(await session.sendAndWait({ prompt }, WalkthroughSchema, REVIEW_TIMEOUT));
  } finally {
    off();
    await deleteSession(c, session.sessionId);
  }
}
