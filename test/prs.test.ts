import { test } from "node:test";
import assert from "node:assert/strict";
import { sandbox, json } from "./helpers.js";

const sb = await sandbox();
const prs = await import("../src/prs.js");
const { saveSettings, DEFAULT_SOURCES } = await import("../src/settings.js");
const { withHost, hostNow } = await import("../src/gh.js");

const prNode = (o: any = {}) => ({
  number: 1, title: "t", url: "u", isDraft: false, headRefOid: "h", author: { login: "bob" }, additions: 3, deletions: 1, changedFiles: 2,
  reviewDecision: "REVIEW_REQUIRED", mergeStateStatus: "CLEAN", createdAt: "2024-01-01", updatedAt: "2024-01-02",
  commits: { nodes: [{ commit: { committedDate: "2024-01-01", statusCheckRollup: { state: "SUCCESS" } } }] },
  assignees: { nodes: [] }, reviewRequests: { nodes: [{ requestedReviewer: { __typename: "User", login: "me" } }] },
  reviews: { nodes: [] }, comments: { nodes: [] }, reviewThreads: { nodes: [] }, ...o,
});
const graphqlFor = (n: number, node: any) => ({ match: `number=${n}`, stdout: json({ data: { repository: { pullRequest: node } } }) });
const found = (...x: [string, number, string?][]) => json(x.map(([repo, number, author]) => ({ repository: { nameWithOwner: repo }, number, author: { login: author ?? "bob" }, isDraft: false })));

test("listPending merges searches, drops own PRs, tags host and key, sorts", async () => {
  await sb.routes([
    { match: "api user --jq .login", stdout: "me\n" },
    { match: "user/teams", stdout: "" },
    { match: "--review-requested=me", stdout: found(["acme/zeta", 2], ["acme/alpha", 5], ["acme/mine", 9, "me"]) },
    { match: "--involves=me", stdout: found(["acme/alpha", 5]) },
    graphqlFor(2, prNode({ number: 2 })),
    graphqlFor(5, prNode({ number: 5 })),
  ]);
  const list = await prs.listPending({ ...DEFAULT_SOURCES, myTeams: false });
  assert.deepEqual(list.map((p) => `${p.repo}#${p.number}`), ["acme/alpha#5", "acme/zeta#2"]);
  assert.equal(list[0].host, "github.test");
  assert.equal(list[0].key, "acme/alpha#5");
  assert.equal(list[0].ci, "SUCCESS");
  assert.equal(list[0].files, 2);
});

test("listPending respects the organisation filter and survives a failing PR lookup", async () => {
  await sb.routes([
    { match: "api user --jq .login", stdout: "me\n" },
    { match: "--review-requested=me", stdout: found(["acme/a", 1], ["other/b", 2], ["acme/c", 3]) },
    { match: "--involves=me", stdout: "[]" },
    graphqlFor(1, prNode({ number: 1 })),
    { match: "number=3", stderr: "boom", code: 1 },
  ]);
  const failures: string[] = [];
  const list = await prs.listPending({ ...DEFAULT_SOURCES, myTeams: false, orgs: ["acme"] }, failures);
  assert.deepEqual(list.map((p) => p.number), [1]);
  assert.equal(failures.length, 1);
  assert.match(failures[0], /^acme\/c#3: /);
});

test("a failing search source does not break the others", async () => {
  await sb.routes([
    { match: "api user --jq .login", stdout: "me\n" },
    { match: "--review-requested=me", stderr: "rate limited", code: 1 },
    { match: "--involves=me", stdout: found(["acme/a", 1]) },
    graphqlFor(1, prNode({ reviewRequests: { nodes: [] }, assignees: { nodes: [{ login: "me" }] } })),
  ]);
  const list = await prs.listPending({ ...DEFAULT_SOURCES, myTeams: false });
  assert.equal(list.length, 1);
  assert.equal(list[0].assignee, true);
});

test("extra query PRs count even when nothing else matches", async () => {
  await sb.routes([
    { match: "api user --jq .login", stdout: "me\n" },
    { match: "-- label:urgent", stdout: found(["acme/a", 4]) },
    graphqlFor(4, prNode({ number: 4, reviewRequests: { nodes: [] } })),
  ]);
  const list = await prs.listPending({ ...DEFAULT_SOURCES, assigned: false, reviewRequested: false, reviewedBefore: false, myTeams: false, extraQuery: "label:urgent" });
  assert.deepEqual(list.map((p) => p.number), [4]);
});

test("team review requests use the teams of the user", async () => {
  await sb.routes([
    { match: "api user --jq .login", stdout: "me\n" },
    { match: "user/teams", stdout: "acme/core\n" },
    { match: "team-review-requested:acme/core", stdout: found(["acme/a", 6]) },
    { match: "--involves=me", stdout: "[]" },
    { match: "--review-requested=me", stdout: "[]" },
    graphqlFor(6, prNode({ number: 6, reviewRequests: { nodes: [{ requestedReviewer: { __typename: "Team", slug: "core", organization: { login: "acme" } } }] } })),
  ]);
  const list = await prs.listPending({ ...DEFAULT_SOURCES, myTeams: true });
  assert.deepEqual(list.map((p) => p.number), [6]);
});

test("listInvolved flags my own PRs and has no head sha", async () => {
  await saveSettings({});
  await sb.routes([
    { match: "api user --jq .login", stdout: "me\n" },
    { match: "search prs", stdout: json([
      { number: 1, repository: { nameWithOwner: "acme/a" }, author: { login: "me" }, title: "mine", url: "u", isDraft: false },
      { number: 2, repository: { nameWithOwner: "acme/b" }, author: { login: "bob" }, title: "wip", url: "u", isDraft: true },
    ]) },
  ]);
  const list = await prs.listInvolved();
  assert.equal(list[0].mine, true);
  assert.equal(list[1].mine, false);
  assert.equal(list[1].title, "[Draft] wip");
  assert.equal(list[0].headSha, "");
});

test("PRs with more than 100 threads are read completely before deciding", async () => {
  const c = (who: string, at: string) => ({ author: { login: who }, createdAt: at });
  const thread = (comments: any[]) => ({ isResolved: false, resolvedBy: null, comments: { nodes: comments } });
  const mine = prNode({
    number: 9, reviewRequests: { nodes: [] },
    reviews: { nodes: [{ author: { login: "me" }, state: "COMMENTED", commit: { oid: "old" } }] },
    reviewThreads: { pageInfo: { hasNextPage: true, endCursor: "C1" }, nodes: [thread([c("me", "2024-01-02"), c("bob", "2024-01-03")])] },
  });
  const more = { data: { repository: { pullRequest: { reviewThreads: { pageInfo: { hasNextPage: false }, nodes: [thread([c("me", "2024-01-02")])] } } } } };
  await sb.routes([
    { match: "api user --jq .login", stdout: "me\n" },
    { match: "--involves=me", stdout: found(["acme/a", 9]) },
    { match: "--review-requested=me", stdout: "[]" },
    { match: "after=C1", stdout: json(more) },
    graphqlFor(9, mine),
  ]);
  // The second page holds a thread I opened that the author never answered, so it is not "replied".
  const list = await prs.listPending({ ...DEFAULT_SOURCES, myTeams: false });
  assert.equal(list.length, 1);
  assert.equal(list[0].authorRepliedAt, undefined);
});

test("getThreads follows pagination and maps ghosts", async () => {
  const page = (_after: string | null, ids: string[], next: boolean) => ({ data: { repository: { pullRequest: { reviewThreads: {
    pageInfo: { hasNextPage: next, endCursor: next ? "C1" : null },
    nodes: ids.map((id) => ({ id, isResolved: id === "T2", resolvedBy: id === "T2" ? { login: "me" } : null, isOutdated: false, path: "a.ts", line: 3, comments: { pageInfo: { hasNextPage: false }, nodes: [{ author: null, body: "hi", createdAt: "2024" }] } })),
  } } } } });
  await sb.routes([
    { match: "after=C1", stdout: json(page("C1", ["T2"], false)) },
    { match: "api graphql", stdout: json(page(null, ["T1"], true)) },
  ]);
  const threads = await prs.getThreads({ owner: "acme", repo: "a", number: 1 });
  assert.deepEqual(threads.map((t) => t.id), ["T1", "T2"]);
  assert.equal(threads[1].resolvedBy, "me");
  assert.equal(threads[0].comments[0].author, "ghost");
});

test("getThreads loads every page of a thread's comments in order", async () => {
  const c = (body: string) => ({ author: { login: "me" }, body, createdAt: "2024" });
  await sb.routes([
    { match: "after=comments-1", stdout: json({ data: { node: { comments: { pageInfo: { hasNextPage: true, endCursor: "comments-2" }, nodes: [c("reply")] } } } }) },
    { match: "after=comments-2", stdout: json({ data: { node: { comments: { pageInfo: { hasNextPage: false, endCursor: null }, nodes: [c("last")] } } } }) },
    { match: "api graphql", stdout: json({ data: { repository: { pullRequest: { reviewThreads: {
      pageInfo: { hasNextPage: false }, nodes: [{ id: "T1", isResolved: false, isOutdated: false, path: "a.ts", line: 3,
        comments: { pageInfo: { hasNextPage: true, endCursor: "comments-1" }, nodes: [c("original")] } }],
    } } } } }) },
  ]);
  const threads = await prs.getThreads({ owner: "acme", repo: "a", number: 1 });
  assert.deepEqual(threads[0].comments.map((c) => c.body), ["original", "reply", "last"]);
});

test("getThreads rejects incomplete comment pagination rather than returning a partial conversation", async () => {
  await sb.routes([
    { match: "api graphql", stdout: json({ data: { repository: { pullRequest: { reviewThreads: {
      pageInfo: { hasNextPage: false }, nodes: [{ id: "T1", isResolved: false, isOutdated: false, path: "a.ts", line: 3,
        comments: { pageInfo: { hasNextPage: true, endCursor: null }, nodes: [] } }],
    } } } } }) },
  ]);
  await assert.rejects(prs.getThreads({ owner: "acme", repo: "a", number: 1 }), /Invalid comment cursor for thread T1/);
});

test("getChecks returns an empty list when gh exits non-zero", async () => {
  await sb.routes([{ match: "pr checks", stderr: "no checks", code: 1 }]);
  assert.deepEqual(await prs.getChecks({ owner: "a", repo: "b", number: 1 }), []);
});

test("getFile encodes the path and ref", async () => {
  await sb.routes([{ match: "contents", stdout: "code" }]);
  assert.equal(await prs.getFile({ owner: "a", repo: "b", number: 1 }, "dir/my file.ts", "feat/x"), "code");
  const [c] = await sb.calls();
  assert.ok(c.args.includes("repos/a/b/contents/dir/my%20file.ts?ref=feat%2Fx"));
});

test("withHost scopes the host of gh calls, even in nested async code", async () => {
  await sb.routes([{ match: "api user", stdout: "me\n" }]);
  await withHost("ghe.example.com", async () => {
    await new Promise((r) => setTimeout(r, 5));
    assert.equal(hostNow(), "ghe.example.com");
    await prs.currentUser();
  });
  await prs.currentUser();
  const calls = await sb.calls();
  assert.deepEqual(calls.map((c) => c.host), ["ghe.example.com", "github.test"]);
});

test("authorReply edge cases", () => {
  const c = (who: string | null, at: string) => ({ author: who ? { login: who } : null, createdAt: at });
  const node = (threads: any[], extra: any = {}) => ({ author: { login: "bob" }, reviews: { nodes: [] }, reviewThreads: { nodes: threads }, ...extra });
  const t = (comments: any[], isResolved = false, resolvedBy?: string) => ({ isResolved, resolvedBy: resolvedBy ? { login: resolvedBy } : null, comments: { nodes: comments } });
  assert.equal(prs.authorReply({ reviews: { nodes: [] } }, "me"), undefined);
  assert.equal(prs.authorReply(node([]), "me"), undefined);
  // a thread I never joined is ignored
  assert.equal(prs.authorReply(node([t([c("bob", "1"), c("carol", "2")])]), "me"), undefined);
  // author spoke, then someone else: not "answered"
  assert.equal(prs.authorReply(node([t([c("me", "1"), c("bob", "2"), c("carol", "3")])]), "me"), undefined);
  // resolved by the author without a reply still counts as dealt with
  assert.equal(prs.authorReply(node([t([c("me", "1"), c("bob", "2")]), t([c("me", "1")], true, "bob")]), "me"), "2");
  // deleted users (null author) never count as the PR author
  assert.equal(prs.authorReply(node([t([c("me", "1"), c(null, "2")])]), "me"), undefined);
});

test("an approval I already gave stays visible as a quiet PR with its state", async () => {
  const review = (oid: string) => ({ state: "APPROVED", submittedAt: "2024-01-03", author: { login: "me" }, commit: { oid } });
  await sb.routes([
    { match: "api user --jq .login", stdout: "me\n" },
    { match: "--review-requested=me", stdout: found(["acme/a", 1]) },
    { match: "--involves=me", stdout: "[]" },
    graphqlFor(1, prNode({ number: 1, reviews: { nodes: [review("h")] }, reviewRequests: { nodes: [] } })),
  ]);
  const quiet: any[] = [];
  const list = await prs.listPending({ ...DEFAULT_SOURCES, myTeams: false }, [], quiet);
  assert.equal(list.length, 0);
  assert.equal(quiet.length, 1);
  assert.equal(quiet[0].myReview, "APPROVED");
  assert.equal(quiet[0].myReviewCurrent, true);
  assert.equal(quiet[0].mine, false);
});
