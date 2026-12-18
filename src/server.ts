import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { randomUUID } from "node:crypto";
import { config } from "./config.js";
import { gh, withHost } from "./gh.js";
import { logError, logInfo, logWarn, withLogContext } from "./log.js";
import { getCommitDiff, getFile, getHeadSha, currentUser, currentUserAvatar, listInvolved, listPending, prKey, type PendingPr, type PrRef } from "./prs.js";
import { addComment, askQuestion, askWalkthrough, decideStep, clearStepDecisions, getWalkthrough, polish, validate, loadPr, removeComment, startReview, startWalkthrough, suggestReply } from "./service.js";
import { replyToThread, setThreadResolved } from "./threads.js";
import { discardAiReview, emptyDraft, listDrafts, loadDraft, patchComment, saveDraft, withDraftLock, type NewComment } from "./drafts.js";
import { isRuleName, readRule, writeRule, RULE_FILES, readRuleSections, writeRuleSections, deleteProfileRules } from "./rules.js";
import { applyHost, listHosts } from "./hosts.js";
import { submit, type ReviewEvent } from "./submit.js";
import { cancelReview, copilotAuth, copilotLogout, listModels, stopAi } from "./ai.js";
import { exportXml, importXml } from "./transfer.js";
import { filterIgnored, loadSettings, sanitizeSources, saveSettings, ticketKeyFor } from "./settings.js";
import { loadTimeline } from "./timeline.js";
import { clearStatsCache, getReviewStats } from "./stats.js";

const clients = new Set<ServerResponse>();
let allPending: PendingPr[] = [];
let pending: PendingPr[] = [];
let allOthers: PendingPr[] = [];
let others: PendingPr[] = [];
let pendingError: string | null = null;
let polled = false;

function broadcast(event: string, data: unknown) {
  const msg = `event: ${event}\ndata: ${JSON.stringify(data)}\n\n`;
  for (const c of clients) c.write(msg);
}

async function applyFilter() {
  const settings = await loadSettings();
  const withTicketKeys = (prs: PendingPr[]) => prs.map((pr) => ({ ...pr, ticketKey: ticketKeyFor(pr, settings) }));
  const next = withTicketKeys(filterIgnored(allPending, settings));
  const waiting = new Set(allPending.map((p) => p.key));
  const rest = withTicketKeys(filterIgnored(allOthers.filter((p) => !waiting.has(p.key)), settings));
  if (JSON.stringify([next, rest]) !== JSON.stringify([pending, others])) {
    pending = next;
    others = rest;
    broadcast("prs", { prs: pending, others });
  }
}

/** Main host first, then the extra hosts from Settings. */
async function searchHosts(): Promise<string[]> {
  const s = await loadSettings();
  return [config.host, ...s.extraHosts.filter((h) => h !== config.host)];
}

async function poll() {
  try {
    const hosts = await searchHosts();
    const partial: string[] = [];
    const quiet: PendingPr[] = [];
    const results = await Promise.allSettled(
      hosts.map((h) => withHost(h, async () => ({
        waiting: await listPending(undefined, partial, quiet),
        involved: await listInvolved().catch((e: unknown) => { logWarn("poll.involved_failed", e, { host: h }); return null; }),
      }))),
    );
    // A failing extra host must not hide the PRs of the others; only report when every host fails.
    const ok = results.flatMap((r) => (r.status === "fulfilled" ? [r.value] : []));
    if (!ok.length) throw (results[0] as PromiseRejectedResult).reason;
    allPending = ok.flatMap((r) => r.waiting);
    const quietByKey = new Map(quiet.map((p) => [p.key, p]));
    const involved = ok.flatMap((r) => r.involved ?? []).map((p) => quietByKey.get(p.key) ?? p);
    allOthers = involved.length || ok.every((r) => r.involved) ? involved : allOthers;
    const failed = results.flatMap((r, i) => (r.status === "rejected" ? [`${hosts[i]}: ${(r.reason as Error).message}`] : []));
    if (partial.length) failed.push(`${partial.length} PR(s) could not be loaded: ${partial.slice(0, 3).join("; ")}${partial.length > 3 ? "…" : ""}`);
    pendingError = failed.length ? failed.join("\n") : null;
    if (failed.length) logWarn("poll.partial_failure", undefined, { count: failed.length, details: failed.join(" | ") });
    await applyFilter();
  } catch (e: unknown) {
    pendingError = e instanceof Error ? e.message : String(e);
    logError("poll.failed", e);
    broadcast("prs-error", { error: pendingError });
  }
  polled = true;
  broadcast("prs", { prs: pending, others });
}

const json = (res: ServerResponse, status: number, body: unknown) => {
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify(body));
};

class HttpError extends Error {
  constructor(readonly status: number, message: string) { super(message); }
}

async function readBody(req: IncomingMessage): Promise<any> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const c of req) {
    size += c.length;
    if (size > 5_000_000) throw new HttpError(413, "Body too large");
    chunks.push(c);
  }
  const text = Buffer.concat(chunks).toString("utf8");
  if (!text) return {};
  try { return JSON.parse(text); } catch { throw new HttpError(400, "Body is not valid JSON"); }
}

const avatars = new Map<string, { at: number; img: { type: string; data: Buffer } | null }>();

/** Avatar of a user on a known host. Cached for a few hours, including misses (bots, deleted users). */
async function avatarFor(login: string, host: string) {
  if (!/^[\w.-]{1,60}(\[bot\])?$/.test(login) || !(await searchHosts()).includes(host)) return null;
  const key = `${host}/${login}`;
  const hit = avatars.get(key);
  if (hit && Date.now() - hit.at < 6 * 3600_000) return hit.img;
  const noAvatar = () => {
    avatars.set(key, { at: Date.now(), img: null });
    return null;
  };
  let u: string;
  try {
    u = (await withHost(host, () => gh(["api", `users/${login}`, "--jq", ".avatar_url"]))).trim();
  } catch (e) {
    logWarn("avatar.url_lookup_failed", e, { host, login });
    return null;
  }
  if (!u.startsWith("https://")) return noAvatar();

  try {
    const r = await fetch(u, { signal: AbortSignal.timeout(10_000) });
    if (r.status === 404) return noAvatar();
    if (!r.ok) {
      logWarn("avatar.image_request_failed", undefined, { host, login, status: r.status });
      return null;
    }
    const type = r.headers.get("content-type") ?? "";
    if (!type.startsWith("image/")) {
      logWarn("avatar.invalid_content_type", undefined, { host, login, contentType: type || "missing" });
      return null;
    }
    const img = { type, data: Buffer.from(await r.arrayBuffer()) };
    avatars.set(key, { at: Date.now(), img });
    return img;
  } catch (e) {
    logWarn("avatar.image_fetch_failed", e, { host, login });
    return null;
  }
}

const PR_ROUTE = /^\/api\/pr\/([^/]+)\/([^/]+)\/(\d+)(?:\/(.*))?$/;

async function handle(req: IncomingMessage, res: ServerResponse) {
  const url = new URL(req.url ?? "/", `http://${req.headers.host}`);
  const path = url.pathname;
  const method = req.method ?? "GET";

  // Local-only service: reject other hosts (DNS rebinding) and cross-site writes.
  const hostOk = /^(127\.0\.0\.1|localhost)(:\d+)?$/.test(req.headers.host ?? "");
  const origin = req.headers.origin;
  if (!hostOk || (method !== "GET" && origin && new URL(origin).host !== req.headers.host)) {
    return json(res, 403, { error: "forbidden" });
  }

  if (!path.startsWith("/api/")) return json(res, 404, { error: "not found" });

  if (path === "/api/events") {
    res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache", connection: "keep-alive" });
    if (polled) res.write(`event: prs\ndata: ${JSON.stringify({ prs: pending, others })}\n\n`);
    clients.add(res);
    req.on("close", () => clients.delete(res));
    return;
  }
  if (path === "/api/avatar") {
    const img = await avatarFor(url.searchParams.get("login") ?? "", url.searchParams.get("host") ?? config.host);
    if (!img) return json(res, 404, { error: "no avatar" });
    res.writeHead(200, { "content-type": img.type, "cache-control": "max-age=86400" });
    return void res.end(img.data);
  }
  if (path === "/api/prs") return json(res, 200, { prs: pending, others, error: pendingError, loaded: polled });
  if (path === "/api/stats") {
    const force = url.searchParams.get("refresh") === "1";
    return json(res, 200, await getReviewStats(await searchHosts(), force));
  }
  if (path === "/api/prs/refresh" && method === "POST") {
    await poll();
    return json(res, 200, { prs: pending, others, error: pendingError, loaded: polled });
  }
  if (path === "/api/settings") {
    if (method === "PUT") {
      const before = await loadSettings();
      const saved = await saveSettings(await readBody(req));
      for (const p of before.profiles) if (!saved.profiles.some((x) => x.id === p.id)) await deleteProfileRules(p.id);
      const hostChanged = await applyHost(saved);
      if (hostChanged || before.extraHosts.join() !== saved.extraHosts.join()) clearStatsCache();
      if (hostChanged) {
        allPending = []; allOthers = []; pending = []; others = []; polled = !saved.autoRefresh;
        await stopAi();
        broadcast("prs", { prs: pending, others });
      }
      if (saved.autoRefresh && (hostChanged || !before.autoRefresh || before.extraHosts.join() !== saved.extraHosts.join() || JSON.stringify(before.sources) !== JSON.stringify(saved.sources))) void poll();
      else await applyFilter();
      return json(res, 200, { ...saved, prs: pending, others });
    }
    return json(res, 200, await loadSettings());
  }
  if (path === "/api/export") {
    res.writeHead(200, { "content-type": "application/xml; charset=utf-8" });
    return void res.end(await exportXml());
  }
  if (path === "/api/import" && method === "POST") {
    const result = await importXml((await readBody(req)).xml);
    await applyFilter();
    return json(res, 200, result);
  }
  if (path === "/api/drafts") return json(res, 200, { drafts: await listDrafts() });
  if (path === "/api/auth") {
    const [copilot, github, avatarUrl] = await Promise.all([
      copilotAuth(),
      currentUser().catch((e: unknown) => { logWarn("auth.github_user_failed", e); return null; }),
      currentUserAvatar().catch((e: unknown) => { logWarn("auth.github_avatar_failed", e); return null; }),
    ]);
    return json(res, 200, { host: config.host, copilot, github, avatarUrl });
  }
  if (path === "/api/auth/logout" && method === "POST") {
    await copilotLogout();
    return json(res, 200, { ok: true });
  }
  if (path === "/api/models") return json(res, 200, { models: await listModels().catch((e: unknown) => { logError("ai.models_list_failed", e); return []; }) });
  if (path === "/api/rule-sections") {
    const profile = url.searchParams.get("profile") || undefined;
    if (method === "PUT") {
      const body = await readBody(req);
      if (!Array.isArray(body.sections)) return json(res, 400, { error: "sections required" });
      await writeRuleSections(body.sections, profile);
    }
    return json(res, 200, { sections: await readRuleSections(profile) });
  }
  if (path === "/api/hosts") return json(res, 200, { hosts: await listHosts(), current: config.host });
  if (path === "/api/sources/preview" && method === "POST") {
    const prs = await listPending(sanitizeSources((await readBody(req)).sources));
    return json(res, 200, { count: prs.length, prs: prs.slice(0, 20).map((p) => ({ repo: p.repo, number: p.number, title: p.title, author: p.author })) });
  }
  if (path === "/api/config") {
    const s = await loadSettings();
    return json(res, 200, { host: config.host, allowPosting: s.allowPosting, model: s.model });
  }

  const rule = /^\/api\/rules(?:\/([\w-]+))?$/.exec(path);
  if (rule) {
    const name = rule[1];
    if (!name) return json(res, 200, { rules: Object.keys(RULE_FILES) });
    if (!isRuleName(name)) return json(res, 404, { error: "unknown rule file" });
    if (method === "PUT") {
      await writeRule(name, String((await readBody(req)).content ?? ""));
      return json(res, 200, { ok: true });
    }
    return json(res, 200, { name, content: await readRule(name) });
  }

  const m = PR_ROUTE.exec(path);
  if (!m) return json(res, 404, { error: "not found" });
  const hostParam = url.searchParams.get("host");
  const pr: PrRef = { owner: decodeURIComponent(m[1]), repo: decodeURIComponent(m[2]), number: Number(m[3]), host: hostParam && HOST_PARAM.test(hostParam) ? hostParam.toLowerCase() : undefined };
  const sub = m[4] ?? "";
  const key = prKey(pr);
  const progress = (event: unknown) => broadcast("progress", { key, event });

  if (sub === "" && method === "GET") return json(res, 200, await loadPr(pr));

  if (sub === "timeline" && method === "GET") return json(res, 200, await loadTimeline(pr));

  if (sub === "walkthrough" && method === "GET") return json(res, 200, { walkthrough: await getWalkthrough(pr) });
  if (sub === "walkthrough" && method === "POST") return json(res, 200, { walkthrough: await startWalkthrough(pr, progress) });
  if (sub === "walkthrough/ask" && method === "POST") {
    const { step, headSha, createdAt, question } = await readBody(req);
    if (!Number.isInteger(step) || step < 0 || typeof headSha !== "string" || typeof createdAt !== "string" ||
        typeof question !== "string" || !question.trim() || question.length > 10_000)
      return json(res, 400, { error: "A valid walkthrough step and question are required" });
    return json(res, 200, { messages: await askWalkthrough(pr, step, headSha, createdAt, question.trim()) });
  }
  if (sub === "walkthrough/decision" && method === "DELETE") return json(res, 200, { walkthrough: await clearStepDecisions(pr) });
  if (sub === "walkthrough/decision" && method === "PUT") {
    const { step, decision } = await readBody(req);
    if (decision !== null && !["good", "doubt", "problem"].includes(decision)) return json(res, 400, { error: "invalid decision" });
    return json(res, 200, { walkthrough: await decideStep(pr, Number(step), decision) });
  }

  if (sub === "review" && method === "POST") {
    const body = await readBody(req);
    const relatedPrs: PrRef[] = Array.isArray(body.relatedPrs) ? body.relatedPrs.slice(0, 10).flatMap((item: any) => {
      if (!item || typeof item.repo !== "string" || !/^[\w.-]+\/[\w.-]+$/.test(item.repo) ||
          !Number.isSafeInteger(item.number) || item.number < 1) return [];
      const [owner, repo] = item.repo.split("/");
      const host = typeof item.host === "string" && HOST_PARAM.test(item.host) ? item.host.toLowerCase() : undefined;
      return [{ owner, repo, number: item.number, host }];
    }) : [];
    const draft = await startReview(pr, progress, relatedPrs);
    broadcast("draft", { key });
    return json(res, 200, { draft });
  }
  if (sub === "review/cancel" && method === "POST") return json(res, 200, { cancelled: await cancelReview(pr) });
  if (sub === "review" && method === "DELETE") {
    const draft = await withDraftLock(key, () => discardAiReview(key));
    broadcast("draft", { key });
    return json(res, 200, { draft });
  }
  if (sub === "ask" && method === "POST") {
    const { question, commentId } = await readBody(req);
    if (!question) return json(res, 400, { error: "question required" });
    const draft = await askQuestion(pr, String(question), commentId, progress);
    return json(res, 200, { draft });
  }

  if (sub === "commit" && method === "POST") {
    const sha = String((await readBody(req)).sha ?? "");
    if (!/^[0-9a-f]{7,40}$/i.test(sha)) return json(res, 400, { error: "a commit sha is required" });
    return json(res, 200, { diff: await getCommitDiff(pr, sha) });
  }

  if (sub === "file" && method === "POST") {
    const { path: filePath, ref } = await readBody(req);
    if (!filePath || !ref) return json(res, 400, { error: "path and ref required" });
    return json(res, 200, { content: await getFile(pr, String(filePath), String(ref)) });
  }

  const tm = /^threads\/([\w-]+)\/(resolve|reply|suggest)$/.exec(sub);
  if (tm && method === "POST") {
    const [, threadId, action] = tm;
    const body = await readBody(req);
    if (action === "suggest") return json(res, 200, await suggestReply(pr, threadId));
    if (action === "reply") return json(res, 200, await replyToThread(threadId, String(body.body ?? ""), body.resolve === true));
    return json(res, 200, await setThreadResolved(threadId, body.resolved !== false));
  }

  if (sub === "polish" && method === "POST") return json(res, 200, await polish(pr, await readBody(req)));
  if (sub === "validate" && method === "POST") return json(res, 200, await validate(pr, await readBody(req)));

  if (sub === "comments" && method === "POST") {
    return json(res, 200, { draft: await addComment(pr, await readBody(req) as NewComment) });
  }

  const cm = /^comments\/([\w-]+)$/.exec(sub);
  if (cm && method === "PATCH") {
    const patch = await readBody(req);
    return withDraftLock(key, async () => {
      const draft = await loadDraft(key);
      if (!draft) return json(res, 404, { error: "no draft" });
      const c = patchComment(draft, cm[1], patch);
      await saveDraft(draft);
      return json(res, 200, { comment: c, draft });
    });
  }

  if (cm && method === "DELETE") return json(res, 200, { draft: await removeComment(pr, cm[1]) });

  if (sub === "submit" && method === "POST") {
    // Approving or commenting does not need an AI review: start from an empty draft.
    const body = await readBody(req);
    const event = (body.event ?? "COMMENT") as ReviewEvent;
    if (!["COMMENT", "APPROVE", "REQUEST_CHANGES"].includes(event)) return json(res, 400, { error: "bad event" });
    // Serialized with other draft edits, so a double click cannot post the same comments twice.
    return withDraftLock(key, async () => {
      const draft = (await loadDraft(key)) ?? emptyDraft(key, await getHeadSha(pr));
      return json(res, 200, await submit(pr, draft, { ...body, event }));
    });
  }

  return json(res, 404, { error: "not found" });
}

const HOST_PARAM = /^[a-z0-9.-]+(:\d+)?$/i;

const server = createServer((req, res) => {
  // PR routes carry ?host= so one backend can serve PRs from several hosts.
  const h = new URL(req.url ?? "/", "http://localhost").searchParams.get("host") ?? "";
  const requestId = randomUUID();
  const path = new URL(req.url ?? "/", `http://${req.headers.host ?? "localhost"}`).pathname;
  res.setHeader("x-request-id", requestId);
  withLogContext({ requestId, method: req.method ?? "UNKNOWN", path }, () =>
    withHost(HOST_PARAM.test(h) ? h.toLowerCase() : undefined, () => handle(req, res)),
  ).catch((e: unknown) => {
    logError("http.request_failed", e, { status: e instanceof HttpError ? e.status : 500 });
    if (!res.headersSent) json(res, e instanceof HttpError ? e.status : 500, {
      error: e instanceof Error ? e.message : String(e),
      requestId,
    });
    else res.end();
  });
});

await applyHost(await loadSettings());

server.listen(config.port, "127.0.0.1", () => {
  logInfo("server.started", { address: `127.0.0.1:${config.port}`, host: config.host, message: `Multiverse on http://127.0.0.1:${config.port}` });
  const loop = async () => {
    const s = await loadSettings();
    await applyHost(s);
    if (s.autoRefresh) await poll();
    else if (!polled) { polled = true; broadcast("prs", { prs: pending, others }); }
    // When off, keep checking the setting so turning it on again works without a restart.
    setTimeout(loop, (s.autoRefresh ? s.pollSeconds : 15) * 1000).unref();
  };
  void loop();
});

for (const sig of ["SIGINT", "SIGTERM"] as const) {
  process.on(sig, () => void stopAi()
    .catch((e: unknown) => logError("ai.shutdown_failed", e, { signal: sig }))
    .finally(() => process.exit(0)));
}
