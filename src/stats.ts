import { graphql, withHost } from "./gh.js";
import { logWarn } from "./log.js";

export interface ReviewedPrSummary {
  repo: string;
  number: number;
  title: string;
  url: string;
  author: string;
  reviewedAt: string;
  host?: string;
}

export interface ReviewStatsMonth {
  /** YYYY-MM in UTC. */
  month: string;
  /** Short 3-letter month label (e.g. "Dec"). */
  label: string;
  count: number;
  current?: boolean;
  prs: ReviewedPrSummary[];
}

export interface ReviewStats {
  thisMonth: number;
  lastMonth: number;
  thisWeek: number;
  monthlyAverage: number;
  threeMonthTotal: number;
  completedRangeLabel: string;
  months: ReviewStatsMonth[];
  fetchedAt: string;
}

interface MonthWindow {
  month: string;
  label: string;
  fromMs: number;
  toMs: number;
  current: boolean;
}

const MONTH_LABELS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const CACHE_TTL_MS = 15 * 60_000;
const MAX_PAGES = 5;

const ymd = (d: Date) => d.toISOString().slice(0, 10);

/** Builds UTC calendar windows for the 3 prior completed months + current month, and the current week (since Monday). */
export function buildStatsWindows(now = new Date()): {
  months: MonthWindow[];
  sinceDate: string;
  weekFromMs: number;
  nowMs: number;
} {
  const year = now.getUTCFullYear();
  const month = now.getUTCMonth();
  const nowMs = now.getTime();

  const months: MonthWindow[] = [];
  for (let offset = 3; offset >= 0; offset--) {
    const start = new Date(Date.UTC(year, month - offset, 1, 0, 0, 0, 0));
    const y = start.getUTCFullYear();
    const m = start.getUTCMonth();
    const isCurrent = offset === 0;
    const endMs = isCurrent ? nowMs : Date.UTC(y, m + 1, 1, 0, 0, 0, 0) - 1;
    months.push({
      month: `${y}-${String(m + 1).padStart(2, "0")}`,
      label: MONTH_LABELS[m],
      fromMs: start.getTime(),
      toMs: endMs,
      current: isCurrent,
    });
  }

  const day = (now.getUTCDay() + 6) % 7;
  const weekStart = new Date(Date.UTC(year, month, now.getUTCDate() - day, 0, 0, 0, 0));
  return {
    months,
    sinceDate: ymd(new Date(months[0].fromMs)),
    weekFromMs: weekStart.getTime(),
    nowMs,
  };
}

const STATS_QUERY = `query($q: String!, $after: String) {
  viewer { login }
  search(query: $q, type: ISSUE, first: 100, after: $after) {
    pageInfo { hasNextPage endCursor }
    nodes {
      ... on PullRequest {
        number
        title
        url
        repository { nameWithOwner }
        author { login }
        reviews(last: 100) {
          nodes {
            submittedAt
            state
            author { login }
          }
        }
      }
    }
  }
}`;

interface SearchResponse {
  data?: {
    viewer?: { login?: string };
    search?: {
      pageInfo?: { hasNextPage?: boolean; endCursor?: string | null };
      nodes?: any[];
    };
  };
}

export type GraphqlRunner = <T>(query: string, vars: Record<string, string | number>) => Promise<T>;

async function fetchHostReviewedPrs(
  host: string,
  query: string,
  runGraphql: GraphqlRunner,
): Promise<{ host: string; me: string; nodes: any[] }> {
  return withHost(host, async () => {
    const nodes: any[] = [];
    let after: string | undefined;
    let me = "";
    for (let page = 0; page < MAX_PAGES; page++) {
      const vars: Record<string, string | number> = { q: query };
      if (after) vars.after = after;
      const res = await runGraphql<SearchResponse>(STATS_QUERY, vars);
      if (!me) me = res.data?.viewer?.login?.toLowerCase() ?? "";
      const search = res.data?.search;
      nodes.push(...(search?.nodes ?? []));
      if (!search?.pageInfo?.hasNextPage || !search.pageInfo.endCursor) break;
      after = search.pageInfo.endCursor;
    }
    return { host, me, nodes };
  });
}

export async function fetchReviewStats(
  hosts: string[],
  now = new Date(),
  runGraphql: GraphqlRunner = graphql,
): Promise<ReviewStats> {
  const { months, sinceDate, weekFromMs, nowMs } = buildStatsWindows(now);
  const query = `type:pr reviewed-by:@me -author:@me updated:>=${sinceDate}`;

  const uniqueHosts = [...new Set(hosts.filter(Boolean))];
  const results = await Promise.allSettled(
    uniqueHosts.map((h) => fetchHostReviewedPrs(h, query, runGraphql)),
  );

  const ok = results.flatMap((r, i) => {
    if (r.status === "fulfilled") return [r.value];
    logWarn("stats.host_failed", r.reason, { host: uniqueHosts[i] });
    return [];
  });
  if (!ok.length) {
    const firstErr = results.find((r): r is PromiseRejectedResult => r.status === "rejected")?.reason;
    throw firstErr instanceof Error ? firstErr : new Error("Could not load review stats");
  }

  const byMonth = months.map(() => new Map<string, ReviewedPrSummary>());
  const weekSet = new Set<string>();

  for (const { host, me, nodes } of ok) {
    for (const node of nodes) {
      const repo: string | undefined = node?.repository?.nameWithOwner;
      const number: number | undefined = node?.number;
      if (!repo || !number) continue;
      const prKey = `${host}/${repo}#${number}`;
      const myReviews = (node.reviews?.nodes ?? []).filter((r: any) =>
        r?.state && r.state !== "PENDING" && r.submittedAt &&
        (!me || r.author?.login?.toLowerCase() === me),
      );
      for (const r of myReviews) {
        const ts = Date.parse(r.submittedAt);
        if (Number.isNaN(ts)) continue;
        if (ts >= weekFromMs && ts <= nowMs) weekSet.add(prKey);
        const idx = months.findIndex((w) => ts >= w.fromMs && ts <= w.toMs);
        if (idx === -1) continue;
        const prev = byMonth[idx].get(prKey);
        if (!prev || r.submittedAt > prev.reviewedAt) {
          byMonth[idx].set(prKey, {
            repo,
            number,
            title: node.title ?? `#${number}`,
            url: node.url ?? "",
            author: node.author?.login ?? "ghost",
            reviewedAt: r.submittedAt,
            ...(uniqueHosts.length > 1 ? { host } : {}),
          });
        }
      }
    }
  }

  const allMonths: ReviewStatsMonth[] = months.map((w, i) => {
    const prs = [...byMonth[i].values()].sort((a, b) => b.reviewedAt.localeCompare(a.reviewedAt));
    return {
      month: w.month,
      label: w.label,
      count: prs.length,
      ...(w.current ? { current: true } : {}),
      prs,
    };
  });

  const completed = allMonths.slice(0, 3);
  const threeMonthTotal = completed.reduce((acc, m) => acc + m.count, 0);
  const monthlyAverage = Math.round((threeMonthTotal / 3) * 10) / 10;
  const completedRangeLabel = `${completed[0]?.label ?? ""}–${completed[2]?.label ?? ""}`;

  return {
    thisMonth: allMonths[3]?.count ?? 0,
    lastMonth: allMonths[2]?.count ?? 0,
    thisWeek: weekSet.size,
    monthlyAverage,
    threeMonthTotal,
    completedRangeLabel,
    months: allMonths.slice(-3),
    fetchedAt: now.toISOString(),
  };
}

let cache: { key: string; at: number; value: ReviewStats } | null = null;
let inflight: { key: string; promise: Promise<ReviewStats> } | null = null;

export function clearStatsCache() {
  cache = null;
}

export async function getReviewStats(hosts: string[], force = false): Promise<ReviewStats> {
  const key = [...new Set(hosts.filter(Boolean))].sort().join(",");
  if (!force && cache && cache.key === key && Date.now() - cache.at < CACHE_TTL_MS) {
    return cache.value;
  }
  if (!force && inflight && inflight.key === key) {
    return inflight.promise;
  }
  const promise = fetchReviewStats(hosts).then((value) => {
    cache = { key, at: Date.now(), value };
    return value;
  }).finally(() => {
    if (inflight?.promise === promise) inflight = null;
  });
  inflight = { key, promise };
  return promise;
}
