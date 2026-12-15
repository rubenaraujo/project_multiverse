import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawn, type ChildProcess } from "node:child_process";
import { request } from "node:http";
import { createServer } from "node:net";
import { join } from "node:path";
import { sandbox, json, DIFF } from "./helpers.js";

const sb = await sandbox();
let child: ChildProcess;
let port = 0;

const freePort = () => new Promise<number>((res) => {
  const s = createServer().listen(0, "127.0.0.1", () => { const p = (s.address() as any).port; s.close(() => res(p)); });
});

function call(method: string, path: string, body?: unknown, headers: Record<string, string> = {}) {
  return new Promise<{ status: number; body: any; text: string; headers: Record<string, any> }>((resolve, reject) => {
    const data = body === undefined ? undefined : JSON.stringify(body);
    const req = request({ host: "127.0.0.1", port, agent: false, path, method, headers: { host: `127.0.0.1:${port}`, ...(data ? { "content-type": "application/json" } : {}), ...headers } }, (res) => {
      let text = "";
      res.on("data", (c) => (text += c));
      res.on("end", () => {
        let parsed: any = null;
        try { parsed = JSON.parse(text); } catch { /* not json */ }
        resolve({ status: res.statusCode!, body: parsed, text, headers: res.headers });
      });
    });
    req.on("error", reject);
    if (data) req.write(data);
    req.end();
  });
}
const get = (p: string, h?: Record<string, string>) => call("GET", p, undefined, h);
const same = () => ({ origin: `http://127.0.0.1:${port}` });

before(async () => {
  await sb.routes([
    { match: "api user --jq .login", stdout: "me\n" },
    { match: "api user --jq .avatar_url", stdout: "http://avatar\n" },
    { match: "search prs", stdout: "[]" },
    { match: "user/teams", stdout: "" },
    { match: "auth status", stdout: json({ hosts: { "github.test": [{ host: "github.test", login: "me", state: "success", active: true }] } }) },
    { match: "pr view 5 --repo acme/shop --json headRefOid", stdout: "abc1234def\n" },
    { match: "pr view 5", stdout: json({ title: "T", body: "", url: "u", author: { login: "bob" }, headRefOid: "abc1234def", baseRefName: "main", headRefName: "f", changedFiles: 1, additions: 2, deletions: 1, comments: [], reviews: [] }) },
    { match: "pr diff 5", stdout: DIFF },
    { match: "pr checks 5", stdout: json([{ name: "ci", state: "SUCCESS" }]) },
    { match: "api graphql", stdout: json({ data: { repository: { pullRequest: { reviewThreads: { pageInfo: { hasNextPage: false }, nodes: [] } } } } }) },
    { match: "--method POST", stdout: "{}" },
  ]);
  port = await freePort();
  child = spawn(process.execPath, ["--import", "tsx", join(import.meta.dirname, "../src/server.ts")], {
    env: { ...process.env, ...sb.env, PORT: String(port), ALLOW_POSTING: "1" },
    stdio: ["ignore", "pipe", "inherit"],
  });
  await new Promise<void>((res, rej) => {
    child.on("exit", (c) => rej(new Error(`server exited ${c}`)));
    child.stdout!.on("data", (d) => String(d).includes("Multiverse on") && res());
  });
});

after(() => { child?.kill(); });

test("only localhost hosts are served (DNS rebinding)", async () => {
  assert.equal((await get("/api/config", { host: "evil.example.com" })).status, 403);
  assert.equal((await get("/api/config", { host: `localhost:${port}` })).status, 200);
  assert.equal((await get("/api/config")).status, 200);
});

test("cross-site writes are rejected, same-origin and origin-less ones are accepted", async () => {
  const evil = await call("PUT", "/api/settings", { language: "Klingon" }, { origin: "http://evil.example.com" });
  assert.equal(evil.status, 403);
  assert.notEqual((await get("/api/settings")).body.language, "Klingon");
  assert.equal((await call("PUT", "/api/settings", { language: "English" }, same())).status, 200);
});

test("unknown routes and path traversal are refused", async () => {
  assert.equal((await get("/api/nope")).status, 404);
  assert.equal((await get("/api/rules/secrets")).status, 404);
  const traversal = await get("/../../etc/passwd");
  assert.ok([400, 404].includes(traversal.status));
  assert.ok(!traversal.text.includes("root:"));
});

test("walkthrough questions reject invalid input without starting AI", async () => {
  const path = "/api/pr/acme/shop/5/walkthrough/ask";
  for (const body of [
    { step: -1, headSha: "abc", createdAt: "date", question: "Why?" },
    { step: 0, headSha: "abc", createdAt: "date", question: "  " },
    { step: 0, headSha: "abc", createdAt: "date", question: "x".repeat(10_001) },
  ]) assert.equal((await call("POST", path, body, same())).status, 400);
});

test("config and auth expose the host, posting flag and the signed-in user", async () => {
  const cfg = (await get("/api/config")).body;
  assert.equal(cfg.host, "github.test");
  assert.equal(cfg.allowPosting, true);
  const auth = (await get("/api/auth")).body;
  assert.equal(auth.github, "me");
  assert.equal(auth.avatarUrl, "http://avatar");
});

test("settings are sanitised on save and returned with the PR lists", async () => {
  const r = await call("PUT", "/api/settings", {
    pollSeconds: 5, ignoredRepos: ["Acme/Old"], tone: "rude", autoRefresh: false,
    ticketRegex: String.raw`TASK-\d+`, ticketRegexByRepo: { "Acme/Shop": String.raw`SHOP-\d+`, invalid: "[" },
  }, same());
  assert.equal(r.status, 200);
  assert.equal(r.body.pollSeconds, 30);
  assert.deepEqual(r.body.ignoredRepos, ["acme/old"]);
  assert.equal(r.body.ticketRegex, String.raw`TASK-\d+`);
  assert.deepEqual(r.body.ticketRegexByRepo, { "acme/shop": String.raw`SHOP-\d+` });
  assert.ok(["friendly", "neutral", "direct"].includes(r.body.tone));
  assert.ok(Array.isArray(r.body.prs));
  assert.deepEqual((await get("/api/settings")).body.ignoredRepos, ["acme/old"]);
  await call("PUT", "/api/settings", { autoRefresh: true }, same());
});

test("rule files can be listed, read and written; unknown names are rejected", async () => {
  const list = (await get("/api/rules")).body.rules as string[];
  assert.ok(list.length > 0);
  const name = list[0];
  const before = (await get(`/api/rules/${name}`)).body.content as string;
  assert.ok(before.length > 0);
  assert.equal((await call("PUT", `/api/rules/${name}`, { content: before }, same())).status, 200);
});

test("rule sections: PUT needs an array, round-trips, and profiles are separate", async () => {
  assert.equal((await call("PUT", "/api/rule-sections", { sections: "x" }, same())).status, 400);
  const secs = (await get("/api/rule-sections")).body.sections;
  assert.ok(secs.length > 0);
  const edited = secs.map((s: any, i: number) => (i ? s : { ...s, items: [...s.items, { text: "Never leave unused code", enabled: true }] }));
  assert.equal((await call("PUT", "/api/rule-sections", { sections: edited }, same())).status, 200);
  const again = (await get("/api/rule-sections")).body.sections;
  assert.ok(again[0].items.some((i: any) => i.text === "Never leave unused code"));
  const profile = (await get("/api/rule-sections?profile=p1")).body.sections;
  assert.ok(profile.length > 0);
});

test("export returns XML and import validates its input", async () => {
  const x = await get("/api/export");
  assert.match(x.headers["content-type"], /application\/xml/);
  assert.match(x.text, /^<\?xml|^<[a-zA-Z]/);
  assert.equal((await call("POST", "/api/import", { xml: x.text }, same())).status, 200);
  assert.equal((await call("POST", "/api/import", { xml: "<nope/>" }, same())).status, 500);
});

test("loading a PR returns info, diff, checks, threads, user and staleness", async () => {
  const r = (await get("/api/pr/acme/shop/5")).body;
  assert.equal(r.info.headRefOid, "abc1234def");
  assert.equal(r.me, "me");
  assert.equal(r.checks[0].name, "ci");
  assert.match(r.diff, /diff --git/);
  assert.equal(r.draft, null);
  assert.equal(r.stale, false);
});

test("manual comment lifecycle: add, patch, delete, with validation", async () => {
  const add = await call("POST", "/api/pr/acme/shop/5/comments", { path: "src/a.py", line: 2, side: "RIGHT", body: "mine" }, same());
  assert.equal(add.status, 200);
  const c = add.body.draft.comments[0];
  assert.equal(c.manual, true);
  assert.equal(c.invalid, undefined);
  const patched = await call("PATCH", `/api/pr/acme/shop/5/comments/${c.id}`, { status: "accepted", body: "edited" }, same());
  assert.equal(patched.body.comment.status, "accepted");
  assert.equal(patched.body.comment.edited, true);
  const failed = await call("PATCH", "/api/pr/acme/shop/5/comments/nope", { status: "dropped" }, same());
  assert.equal(failed.status, 500);
  assert.match(failed.body.requestId, /^[0-9a-f-]{36}$/);
  assert.equal(failed.headers["x-request-id"], failed.body.requestId);
  assert.equal((await call("PATCH", "/api/pr/acme/shop/6/comments/x", {}, same())).status, 404);
  assert.equal((await get("/api/drafts")).body.drafts.some((x: any) => x.key === "acme/shop#5"), true);
  assert.deepEqual((await call("DELETE", `/api/pr/acme/shop/5/comments/${c.id}`, undefined, same())).body.draft.comments, []);
});

test("ask and file endpoints validate their bodies", async () => {
  assert.equal((await call("POST", "/api/pr/acme/shop/5/ask", {}, same())).status, 400);
  assert.equal((await call("POST", "/api/pr/acme/shop/5/file", { path: "a" }, same())).status, 400);
});

test("submit: bad event is rejected, an approve posts exactly one review", async () => {
  assert.equal((await call("POST", "/api/pr/acme/shop/5/submit", { event: "MERGE" }, same())).status, 400);
  await sb.routes([
    { match: "pr view 5 --repo acme/shop --json headRefOid", stdout: "abc1234def\n" },
    { match: "--method POST", stdout: "{}" },
  ]);
  const r = await call("POST", "/api/pr/acme/shop/5/submit", { event: "APPROVE", body: "LGTM", dryRun: false }, same());
  assert.equal(r.status, 200);
  assert.equal(r.body.dryRun, false);
  const posts = (await sb.calls()).filter((c) => c.args.includes("--method"));
  assert.equal(posts.length, 1);
  assert.equal(JSON.parse(posts[0].input!).event, "APPROVE");
  assert.ok(posts[0].args.includes("repos/acme/shop/pulls/5/reviews"));
});

test("dry run over the API never calls GitHub", async () => {
  await sb.routes([{ match: "pr view 5 --repo acme/shop --json headRefOid", stdout: "abc1234def\n" }]);
  const r = await call("POST", "/api/pr/acme/shop/5/submit", { event: "APPROVE", dryRun: true }, same());
  assert.equal(r.body.dryRun, true);
  assert.ok(!(await sb.calls()).some((c) => c.args.includes("--method")));
});

test("the ?host= parameter targets the PR's own host, invalid hosts are ignored", async () => {
  await sb.routes([
    { match: "pr view 5 --repo acme/shop --json headRefOid", stdout: "abc1234def\n" },
    { match: "pr view 5", stdout: json({ title: "T", body: "", url: "u", author: { login: "bob" }, headRefOid: "abc1234def", baseRefName: "m", headRefName: "f", changedFiles: 0, additions: 0, deletions: 0, comments: [], reviews: [] }) },
    { match: "pr diff", stdout: "" }, { match: "pr checks", stdout: "[]" }, { match: "api user", stdout: "me\n" },
    { match: "api graphql", stdout: json({ data: { repository: { pullRequest: { reviewThreads: { pageInfo: { hasNextPage: false }, nodes: [] } } } } }) },
  ]);
  await get("/api/pr/acme/shop/5?host=Ghe.Example.com");
  await get("/api/pr/acme/shop/5?host=bad%20host");
  const hosts = new Set((await sb.calls()).map((c) => c.host));
  assert.ok(hosts.has("ghe.example.com"));
  assert.ok(hosts.has("github.test"));
});

test("the event stream replays the current PR lists to a new client", async () => {
  const text = await new Promise<string>((resolve, reject) => {
    const req = request({ host: "127.0.0.1", port, path: "/api/events", headers: { host: `127.0.0.1:${port}` } }, (res) => {
      assert.match(res.headers["content-type"]!, /text\/event-stream/);
      res.on("data", (c) => { resolve(String(c)); req.destroy(); });
    });
    req.on("error", () => {});
    req.setTimeout(10_000, () => reject(new Error("no event")));
    req.end();
  });
  assert.match(text, /event: prs/);
});

test("refresh endpoint polls and reports an empty list", async () => {
  await sb.routes([
    { match: "api user --jq .login", stdout: "me\n" }, { match: "search prs", stdout: "[]" }, { match: "user/teams", stdout: "" },
  ]);
  const r = await call("POST", "/api/prs/refresh", {}, same());
  assert.deepEqual(r.body.prs, []);
  assert.equal(r.body.loaded, true);
  assert.equal(r.body.error, null);
});

test("refresh reports gh failures instead of crashing the server", async () => {
  await sb.routes([{ match: "api user", stderr: "not logged in", code: 1 }, { match: "search", stderr: "x", code: 1 }]);
  const r = await call("POST", "/api/prs/refresh", {}, same());
  assert.match(r.body.error, /not logged in/);
  assert.equal((await get("/api/config")).status, 200);
});

test("a body over the size limit is rejected", async () => {
  const r = await call("PUT", "/api/settings", { language: "x".repeat(5_100_000) }, same());
  assert.equal(r.status, 413);
  assert.match(r.body.error, /too large/i);
});

test("a body that is not JSON is a 400, and the server keeps working", async () => {
  const r = await new Promise<number>((resolve, reject) => {
    const req = request({ host: "127.0.0.1", port, agent: false, path: "/api/settings", method: "PUT", headers: { host: `127.0.0.1:${port}`, origin: `http://127.0.0.1:${port}`, "content-type": "application/json" } }, (res) => { res.resume(); res.on("end", () => resolve(res.statusCode!)); });
    req.on("error", reject);
    req.end("{not json");
  });
  assert.equal(r, 400);
  assert.equal((await call("GET", "/api/config")).status, 200);
});
