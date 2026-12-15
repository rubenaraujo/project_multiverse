import { gh, ghJson, graphql, hostNow, withHost } from "./gh.js";
import { loadSettings, type Sources } from "./settings.js";
import { config } from "./config.js";
import { logWarn } from "./log.js";

export interface PendingPr {
  repo: string;
  number: number;
  title: string;
  url: string;
  author: string;
  lastCommit?: string;
  headSha: string;
  assignee?: boolean;
  reviewRequested?: boolean;
  reviewedBefore: boolean;
  /** Open PR I am involved in that is not waiting on me (only set for the "all involved" list). */
  mine?: boolean;
  /** GitHub host the PR lives on. */
  host?: string;
  /** Identifies the PR across hosts; also the name of its draft. */
  key?: string;
  /** Ticket key extracted from the title for sidebar grouping. */
  ticketKey?: string;
  additions?: number;
  deletions?: number;
  files?: number;
  /** Combined CI state of the last commit: SUCCESS, FAILURE, PENDING... */
  ci?: string;
  /** Review decision: APPROVED, CHANGES_REQUESTED or REVIEW_REQUIRED. */
  decision?: string;
  approvals?: number;
  /** My latest approving or rejecting review, and whether it was made on the current head commit. */
  myReview?: "APPROVED" | "CHANGES_REQUESTED";
  myReviewCurrent?: boolean;
  /** GitHub merge state: CLEAN, BLOCKED, BEHIND, DIRTY (conflicts), UNSTABLE, HAS_HOOKS or UNKNOWN. */
  mergeState?: string;
  /** When the PR author last answered one of my comments with nothing newer from me. Set only then. */
  authorRepliedAt?: string;
  createdAt?: string;
  updatedAt?: string;
}

const PR_QUERY = `query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) {
      number title url isDraft headRefOid additions deletions changedFiles reviewDecision mergeStateStatus createdAt updatedAt
      author { login }
      assignees(first: 20) { nodes { login } }
      reviewRequests(first: 50) {
        nodes { requestedReviewer { __typename ... on User { login } ... on Team { slug organization { login } } } }
      }
      reviews(last: 100) { nodes { state submittedAt author { login } commit { oid } } }
      comments(last: 100) { nodes { createdAt author { login } } }
      reviewThreads(first: 100) { pageInfo { hasNextPage endCursor } nodes { isResolved resolvedBy { login } comments(last: 30) { nodes { createdAt author { login } } } } }
      commits(last: 1) { nodes { commit { committedDate statusCheckRollup { state } } } }
    }
  }
}`;

const MORE_THREADS_QUERY = `query($owner: String!, $name: String!, $number: Int!, $after: String!) {
  repository(owner: $owner, name: $name) { pullRequest(number: $number) {
    reviewThreads(first: 100, after: $after) {
      pageInfo { hasNextPage endCursor }
      nodes { isResolved resolvedBy { login } comments(last: 30) { nodes { createdAt author { login } } } }
    } } } }`;

const MAX_THREAD_PAGES = 10;

/** The first query returns 100 threads; busy PRs have more, and missing one could hide an unanswered thread. */
async function withAllThreads(node: any, owner: string, name: string): Promise<any> {
  let page = node?.reviewThreads;
  if (!page?.pageInfo?.hasNextPage) return node;
  const nodes = [...page.nodes];
  for (let i = 0; i < MAX_THREAD_PAGES && page.pageInfo.hasNextPage; i++) {
    const res = await graphql<any>(MORE_THREADS_QUERY, { owner, name, number: node.number, after: page.pageInfo.endCursor });
    page = res.data.repository.pullRequest.reviewThreads;
    nodes.push(...page.nodes);
  }
  return { ...node, reviewThreads: { nodes } };
}

/** People whose latest opinionated review is an approval. */
function approvals(node: any): number {
  const latest = new Map<string, string>();
  for (const r of node.reviews.nodes) {
    if (r.author?.login && ["APPROVED", "CHANGES_REQUESTED", "DISMISSED"].includes(r.state)) latest.set(r.author.login, r.state);
  }
  return [...latest.values()].filter((s) => s === "APPROVED").length;
}

/**
 * Latest time the PR author answered, but only once every thread where I commented has been dealt with:
 * the author spoke last, or resolved it. Threads I resolved myself are ignored. One pending thread means no.
 */
export function authorReply(node: any, me: string): string | undefined {
  const author = node.author?.login;
  if (!author) return undefined;
  // A review or approval I submitted counts as having answered everything before it.
  const reviewedAt: string | undefined = (node.reviews?.nodes ?? []).filter((r: any) => r.author?.login === me && r.state !== "PENDING" && r.submittedAt).map((r: any) => r.submittedAt).sort().at(-1);
  let latest: string | undefined;
  for (const t of node.reviewThreads?.nodes ?? []) {
    if (t.isResolved && t.resolvedBy?.login === me) continue;
    const list: any[] = t.comments.nodes;
    const mine = list.filter((c) => c.author?.login === me).map((c) => c.createdAt);
    if (!mine.length) continue;
    const mineAt = [...mine, ...(reviewedAt ? [reviewedAt] : [])].sort().at(-1)!;
    const replies = list.filter((c) => c.author?.login === author && c.createdAt > mineAt).map((c) => c.createdAt).sort();
    const last = list.map((c) => c.createdAt).sort().at(-1)!;
    const answered = replies.length > 0 && list.find((c) => c.createdAt === last)?.author?.login === author;
    if (!answered && !t.isResolved) return undefined;
    if (replies.length && (!latest || replies.at(-1)! > latest)) latest = replies.at(-1);
  }
  return latest;
}

/** Decides from one PR's data whether it is waiting on me, according to the configured sources. Null when it is not. */
export function evaluatePr(node: any, ctx: { repo: string; me: string; teams: string[]; sources: Sources; viaQuery?: boolean }): PendingPr | null {
  return evaluate(node, ctx).pr;
}

/** Like evaluatePr, but a PR hidden only because I already acted on it comes back as `quiet`. */
export function evaluate(node: any, ctx: { repo: string; me: string; teams: string[]; sources: Sources; viaQuery?: boolean }): { pr: PendingPr | null; quiet: PendingPr | null } {
  const none = { pr: null, quiet: null };
  const { me, teams, sources: src } = ctx;
  if (!node || node.author?.login === me || (node.isDraft && !src.includeDrafts)) return none;
  const head: string = node.headRefOid;
  const lastCommit: string | undefined = node.commits.nodes.at(-1)?.commit.committedDate;
  const assignee = node.assignees.nodes.some((a: any) => a.login === me);
  const reviewers = node.reviewRequests.nodes.map((n: any) => n.requestedReviewer).filter(Boolean);
  const direct = reviewers.some((r: any) => r.__typename !== "Team" && r.login === me);
  const viaTeam = reviewers.some((r: any) => r.__typename === "Team" && teams.includes(`${r.organization.login}/${r.slug}`));
  const mine = node.reviews.nodes.filter((r: any) => r.author?.login === me && r.state !== "PENDING");
  const reviewedBefore = mine.length > 0;
  const acted =
    mine.some((r: any) => r.commit?.oid === head) ||
    node.comments.nodes.some((c: any) => c.author?.login === me && lastCommit && c.createdAt > lastCommit);
  const requested = (src.reviewRequested && direct) || (src.myTeams && viaTeam);
  const repliedAt = reviewedBefore || node.reviewThreads ? authorReply(node, me) : undefined;
  const replied = !!repliedAt && src.reviewedBefore;
  const waiting = (src.assigned && assignee) || requested || (src.reviewedBefore && reviewedBefore) || replied || !!ctx.viaQuery;
  const decided = mine.filter((r: any) => ["APPROVED", "CHANGES_REQUESTED", "DISMISSED"].includes(r.state)).at(-1);
  const myReview = decided && decided.state !== "DISMISSED" ? decided.state : undefined;
  const info = {
    repo: ctx.repo, number: node.number, title: node.isDraft ? `[Draft] ${node.title}` : node.title, url: node.url,
    author: node.author?.login ?? "ghost", lastCommit, headSha: head, assignee, reviewRequested: requested, reviewedBefore,
    additions: node.additions, deletions: node.deletions, files: node.changedFiles,
    ci: node.commits.nodes.at(-1)?.commit.statusCheckRollup?.state ?? undefined,
    decision: node.reviewDecision ?? undefined, approvals: approvals(node), mergeState: node.mergeStateStatus ?? undefined, authorRepliedAt: replied ? repliedAt : undefined, createdAt: node.createdAt, updatedAt: node.updatedAt,
    myReview, myReviewCurrent: myReview ? decided.commit?.oid === head : undefined,
  };
  if (!waiting) return none;
  return src.skipIfActed && acted && !replied ? { pr: null, quiet: { ...info, mine: false } } : { pr: info, quiet: null };
}

async function search(args: string[], limit: number): Promise<{ repo: string; number: number; author: string; isDraft: boolean }[]> {
  const out = await gh(["search", "prs", "--state=open", "--limit", String(limit), "--json", "number,repository,author,isDraft", ...args]);
  return (JSON.parse(out) as any[]).map((p) => ({ repo: p.repository.nameWithOwner, number: p.number, author: p.author?.login ?? "ghost", isDraft: p.isDraft }));
}

const inOrgs = (repo: string, orgs: string[]) => !orgs.length || orgs.includes(repo.split("/")[0].toLowerCase());

async function myTeams(): Promise<string[]> {
  const out = await gh(["api", "user/teams", "--paginate", "--jq", '.[] | "\\(.organization.login)/\\(.slug)"'])
    .catch((e: unknown) => { logWarn("prs.team_lookup_failed", e, { host: hostNow() }); return ""; });
  return out.split("\n").map((l) => l.trim()).filter(Boolean);
}

async function mapLimit<T, R>(items: T[], n: number, fn: (x: T) => Promise<R>): Promise<R[]> {
  const out: R[] = new Array(items.length);
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(n, items.length) }, async () => {
    while (next < items.length) {
      const i = next++;
      out[i] = await fn(items[i]);
    }
  }));
  return out;
}

/** Stamps a PR with the host the current call targets and its cross-host key. */
function tag(p: PendingPr): PendingPr {
  const host = hostNow();
  const [owner, repo] = p.repo.split("/");
  return { ...p, host, key: prKey({ owner, repo, number: p.number, host }) };
}

/** Open PRs waiting on me. What counts is set in Settings > Pull requests (sources). */
export async function listPending(sources?: Sources, failures: string[] = [], quiet: PendingPr[] = []): Promise<PendingPr[]> {
  const src = sources ?? (await loadSettings()).sources;
  const me = await currentUser();
  const teams = src.myTeams ? await myTeams() : [];
  const searches: { args: string[]; viaQuery?: boolean }[] = [];
  if (src.assigned || src.reviewedBefore) searches.push({ args: [`--involves=${me}`] });
  if (src.reviewRequested) searches.push({ args: [`--review-requested=${me}`] });
  for (const t of teams) searches.push({ args: [`team-review-requested:${t}`] });
  // After "--", so a leading dash (negated qualifier) is part of the query and not a flag.
  if (src.extraQuery) searches.push({ args: ["--", ...src.extraQuery.split(" ")], viaQuery: true });

  const found = new Map<string, { repo: string; number: number; viaQuery: boolean }>();
  const results = await Promise.all(searches.map((q) => search(q.args, src.limit).then((r) => r.map((x) => ({ ...x, viaQuery: !!q.viaQuery })), (e: Error) => { failures.push(`search: ${e.message}`); return []; })));
  for (const r of results.flat()) {
    if (!inOrgs(r.repo, src.orgs) || r.author === me || (r.isDraft && !src.includeDrafts)) continue;
    const key = `${r.repo}#${r.number}`;
    found.set(key, { repo: r.repo, number: r.number, viaQuery: (found.get(key)?.viaQuery ?? false) || r.viaQuery });
  }
  const prs = await mapLimit([...found.values()], 8, async (c) => {
    try {
      const [owner, name] = c.repo.split("/");
      const res = await graphql<any>(PR_QUERY, { owner, name, number: c.number });
      const r = evaluate(await withAllThreads(res.data.repository.pullRequest, owner, name), { repo: c.repo, me, teams, sources: src, viaQuery: c.viaQuery });
      if (r.quiet) quiet.push(tag(r.quiet));
      return r.pr;
    } catch (e) {
      failures.push(`${c.repo}#${c.number}: ${(e as Error).message}`);
      return null;
    }
  });
  return prs.filter((p): p is PendingPr => !!p).sort((a, b) => a.repo.localeCompare(b.repo) || a.number - b.number).map(tag);
}

/** Every open PR I am involved in, including those not waiting on me. headSha is unknown here. */
export async function listInvolved(): Promise<PendingPr[]> {
  const { orgs, limit } = (await loadSettings()).sources;
  const me = await currentUser();
  const out = await gh(["search", "prs", `--involves=${me}`, "--state=open", "--limit", String(limit), "--json", "number,repository,author,title,url,isDraft"]);
  return (JSON.parse(out) as any[]).filter((p) => inOrgs(p.repository.nameWithOwner, orgs)).map((p) => tag({
    repo: p.repository.nameWithOwner,
    number: p.number,
    title: p.isDraft ? `[Draft] ${p.title}` : p.title,
    url: p.url,
    author: p.author?.login ?? "ghost",
    headSha: "",
    reviewedBefore: false,
    mine: p.author?.login === me,
  }));
}

export interface PrRef {
  owner: string;
  repo: string;
  number: number;
  host?: string;
}

export const slug = (r: PrRef) => `${r.owner}/${r.repo}`;
/** Keys of PRs on the main host stay as owner/repo#n so existing drafts keep working. */
export const prKey = (r: PrRef) => `${r.host && r.host !== config.host ? `${r.host}/` : ""}${r.owner}/${r.repo}#${r.number}`;

export interface PrInfo {
  title: string;
  body: string;
  url: string;
  author: { login: string };
  headRefOid: string;
  baseRefName: string;
  headRefName: string;
  changedFiles: number;
  additions: number;
  deletions: number;
  comments: { author: { login: string }; body: string }[];
  reviews: { author: { login: string }; state: string; body: string }[];
}

export const getInfo = (r: PrRef) =>
  ghJson<PrInfo>([
    "pr", "view", String(r.number), "--repo", slug(r),
    "--json", "title,body,url,author,headRefOid,baseRefName,headRefName,changedFiles,additions,deletions,comments,reviews",
  ]);

export const getDiff = (r: PrRef) => gh(["pr", "diff", String(r.number), "--repo", slug(r)]);

/** The diff one commit introduces, as a unified diff. */
export const getCommitDiff = (r: PrRef, sha: string) =>
  gh(["api", `repos/${r.owner}/${r.repo}/commits/${sha}`, "-H", "Accept: application/vnd.github.diff"]);

export async function getChecks(r: PrRef): Promise<{ name: string; state: string }[]> {
  try {
    return await ghJson(["pr", "checks", String(r.number), "--repo", slug(r), "--json", "name,state"]);
  } catch {
    return []; // `gh pr checks` exits non-zero when there are no checks or some failed
  }
}

export async function getHeadSha(r: PrRef): Promise<string> {
  return (await gh(["pr", "view", String(r.number), "--repo", slug(r), "--json", "headRefOid", "--jq", ".headRefOid"])).trim();
}

export async function currentUser(): Promise<string> {
  return (await gh(["api", "user", "--jq", ".login"])).trim();
}

export async function currentUserAvatar(): Promise<string | null> {
  return (await gh(["api", "user", "--jq", ".avatar_url"])).trim() || null;
}

export interface Thread {
  id: string;
  isResolved: boolean;
  resolvedBy?: string;
  isOutdated: boolean;
  path: string;
  line: number | null;
  originalLine?: number | null;
  startLine?: number | null;
  diffSide?: "LEFT" | "RIGHT";
  comments: { author: string; body: string; createdAt: string }[];
}

const THREADS_QUERY = `query($owner: String!, $name: String!, $number: Int!, $after: String) {
  repository(owner: $owner, name: $name) { pullRequest(number: $number) {
    reviewThreads(first: 100, after: $after) {
      pageInfo { hasNextPage endCursor }
      nodes { id isResolved resolvedBy { login } isOutdated path line originalLine startLine diffSide
        comments(first: 20) { pageInfo { hasNextPage endCursor } nodes { author { login } body createdAt } } }
    } } } }`;

const THREAD_COMMENTS_QUERY = `query($id: ID!, $after: String!) {
  node(id: $id) { ... on PullRequestReviewThread {
    comments(first: 100, after: $after) {
      pageInfo { hasNextPage endCursor }
      nodes { author { login } body createdAt }
    }
  } }
}`;

export async function getThreads(r: PrRef): Promise<Thread[]> {
  const threads: Thread[] = [];
  let after = "";
  for (;;) {
    const vars: Record<string, string | number> = { owner: r.owner, name: r.repo, number: r.number };
    if (after) vars.after = after;
    const res = await graphql<any>(THREADS_QUERY, vars);
    const rt = res.data.repository.pullRequest.reviewThreads;
    for (const n of rt.nodes) {
      const comments = [...n.comments.nodes];
      let page = n.comments.pageInfo;
      const cursors = new Set<string>();
      while (page.hasNextPage) {
        if (!page.endCursor || cursors.has(page.endCursor)) throw new Error(`Invalid comment cursor for thread ${n.id}`);
        cursors.add(page.endCursor);
        const more = await graphql<any>(THREAD_COMMENTS_QUERY, { id: n.id, after: page.endCursor });
        const connection = more.data.node?.comments;
        if (!connection) throw new Error(`Could not load comments for thread ${n.id}`);
        comments.push(...connection.nodes);
        page = connection.pageInfo;
      }
      threads.push({
        id: n.id, isResolved: n.isResolved, resolvedBy: n.resolvedBy?.login, isOutdated: n.isOutdated, path: n.path, line: n.line,
        originalLine: n.originalLine, startLine: n.startLine, diffSide: n.diffSide,
        comments: comments.map((c: any) => ({ author: c.author?.login ?? "ghost", body: c.body, createdAt: c.createdAt })),
      });
    }
    if (!rt.pageInfo.hasNextPage) return threads;
    after = rt.pageInfo.endCursor;
  }
}

export async function getFile(r: PrRef, path: string, ref: string): Promise<string> {
  // Called from the AI session's tool handler, which runs outside the request that started it.
  return withHost(r.host, () => gh(["api", `repos/${slug(r)}/contents/${path.split("/").map(encodeURIComponent).join("/")}?ref=${encodeURIComponent(ref)}`,
    "-H", "Accept: application/vnd.github.raw+json"]));
}
