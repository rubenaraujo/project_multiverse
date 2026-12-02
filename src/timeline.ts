import { graphql } from "./gh.js";
import type { PrRef } from "./prs.js";

export type TimelineKind = "opened" | "commits" | "approved" | "changes" | "reviewed" | "comment" | "ready" | "draft" | "merged" | "closed" | "reopened" | "forcePush" | "requested";

export interface TimelineEvent {
  kind: TimelineKind;
  at: string;
  actor: string;
  /** Short human text, e.g. "approved" or "3 commits". */
  title: string;
  /** Optional extra line: the latest commit headline, or how many commits came with the opening. */
  detail?: string;
  /** Review comments left with a review. */
  comments?: number;
  /** For a review: commits pushed after the one it was written on. Absent when it is on the latest commit or the commit is unknown. */
  newerCommits?: number;
  /** For commit events: each commit, so one can be opened on its own. */
  commitList?: { oid: string; short: string; headline: string }[];
  /** Written by a bot account (GitHub Apps, Actions, scanners). */
  bot?: boolean;
}

export interface Timeline { events: TimelineEvent[]; commits: number; ci: string | null; truncated: boolean }

const QUERY = `query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) { pullRequest(number: $number) {
    createdAt author { login __typename }
    commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
    timelineItems(first: 250, itemTypes: [PULL_REQUEST_COMMIT, PULL_REQUEST_REVIEW, ISSUE_COMMENT, READY_FOR_REVIEW_EVENT, CONVERT_TO_DRAFT_EVENT, MERGED_EVENT, CLOSED_EVENT, REOPENED_EVENT, HEAD_REF_FORCE_PUSHED_EVENT, REVIEW_REQUESTED_EVENT]) {
      pageInfo { hasNextPage }
      nodes { __typename
        ... on PullRequestCommit { commit { oid abbreviatedOid messageHeadline committedDate author { user { login } name } } }
        ... on PullRequestReview { state submittedAt body author { login __typename } comments { totalCount } commit { abbreviatedOid } }
        ... on IssueComment { createdAt author { login __typename } }
        ... on ReadyForReviewEvent { createdAt actor { login __typename } }
        ... on ConvertToDraftEvent { createdAt actor { login __typename } }
        ... on MergedEvent { createdAt actor { login __typename } }
        ... on ClosedEvent { createdAt actor { login __typename } }
        ... on ReopenedEvent { createdAt actor { login __typename } }
        ... on HeadRefForcePushedEvent { createdAt actor { login __typename } beforeCommit { abbreviatedOid } afterCommit { abbreviatedOid messageHeadline } }
        ... on ReviewRequestedEvent { createdAt actor { login __typename } requestedReviewer { ... on User { login } ... on Team { name } } }
      }
    }
  } }
}`;

const REVIEW_KINDS: TimelineKind[] = ["approved", "changes", "reviewed"];

const excerpt = (s: string | null | undefined, n = 140) => {
  const t = (s ?? "").replace(/\s+/g, " ").trim();
  return t ? (t.length > n ? `${t.slice(0, n - 1)}…` : t) : undefined;
};

/** Turns the raw GraphQL nodes into a flat list, oldest first. Commits made before the PR was opened belong to the opening; consecutive commits or reviews by one person with nothing in between are folded. */
export function buildTimeline(pr: any): Timeline {
  const opened = Date.parse(pr.createdAt);
  const raw: TimelineEvent[] = [];
  let before = 0;
  const oids: string[] = [];
  const oidAt: number[] = [];
  const bots = new Set<string>();
  const reviewOid = new Map<TimelineEvent, string>();
  // Timeline items arrive in order, but a rebased or amended commit keeps its old date; never let one land before what came earlier.
  let floor = 0;
  for (const n of pr.timelineItems?.nodes ?? []) {
    const actor = n.actor?.login ?? n.author?.login ?? "ghost";
    if ((n.actor ?? n.author)?.__typename === "Bot") bots.add(actor);
    const stamp = Date.parse(n.createdAt ?? n.submittedAt ?? "");
    if (n.__typename !== "PullRequestCommit" && stamp > floor) floor = stamp;
    switch (n.__typename) {
      case "PullRequestCommit": {
        const c = n.commit;
        if (c.abbreviatedOid) { oids.push(c.abbreviatedOid); oidAt.push(Date.parse(c.committedDate)); }
        if (!floor && Date.parse(c.committedDate) <= opened) { before++; break; }
        const at = Date.parse(c.committedDate) < floor ? new Date(floor + 1).toISOString() : c.committedDate;
        raw.push({ kind: "commits", at, actor: c.author?.user?.login ?? c.author?.name ?? "unknown", title: "1 commit", detail: excerpt(c.messageHeadline),
          commitList: c.oid ? [{ oid: c.oid, short: c.abbreviatedOid ?? String(c.oid).slice(0, 7), headline: excerpt(c.messageHeadline, 200) ?? "" }] : undefined });
        break;
      }
      case "PullRequestReview": {
        if (n.state === "PENDING" || !n.submittedAt) break;
        const kind = n.state === "APPROVED" ? "approved" : n.state === "CHANGES_REQUESTED" ? "changes" : "reviewed";
        const title = kind === "approved" ? "approved" : kind === "changes" ? "requested changes" : "reviewed";
        const comments = n.comments?.totalCount || undefined;
        // Replying to a thread makes GitHub create an empty review; it says nothing the thread does not.
        if (kind === "reviewed" && !n.body?.trim() && !comments) break;
        const ev: TimelineEvent = { kind, at: n.submittedAt, actor, title, comments, detail: n.commit?.abbreviatedOid ? `on ${n.commit.abbreviatedOid}` : undefined };
        if (n.commit?.abbreviatedOid) reviewOid.set(ev, n.commit.abbreviatedOid);
        raw.push(ev);
        break;
      }
      case "IssueComment": raw.push({ kind: "comment", at: n.createdAt, actor, title: "commented" }); break;
      case "ReadyForReviewEvent": raw.push({ kind: "ready", at: n.createdAt, actor, title: "marked ready for review" }); break;
      case "ConvertToDraftEvent": raw.push({ kind: "draft", at: n.createdAt, actor, title: "converted to draft" }); break;
      case "MergedEvent": raw.push({ kind: "merged", at: n.createdAt, actor, title: "merged" }); break;
      case "ClosedEvent": raw.push({ kind: "closed", at: n.createdAt, actor, title: "closed" }); break;
      case "ReopenedEvent": raw.push({ kind: "reopened", at: n.createdAt, actor, title: "reopened" }); break;
      case "HeadRefForcePushedEvent": {
        const from = n.beforeCommit?.abbreviatedOid, to = n.afterCommit?.abbreviatedOid;
        const detail = [from && to ? `${from} → ${to}` : to, excerpt(n.afterCommit?.messageHeadline)].filter(Boolean).join(" · ") || undefined;
        raw.push({ kind: "forcePush", at: n.createdAt, actor, title: "force-pushed the branch (rewrote history)", detail });
        break;
      }
      case "ReviewRequestedEvent": {
        const who = n.requestedReviewer?.login ?? n.requestedReviewer?.name;
        if (who) raw.push({ kind: "requested", at: n.createdAt, actor, title: `requested a review from ${who}` });
        break;
      }
    }
  }
  for (const [ev, oid] of reviewOid) {
    const i = oids.lastIndexOf(oid);
    if (i < 0) continue;
    // only commits that already existed when the review was submitted
    const newer = oidAt.slice(i + 1).filter((t) => t <= Date.parse(ev.at)).length;
    if (newer > 0) ev.newerCommits = newer;
  }
  raw.sort((a, b) => Date.parse(a.at) - Date.parse(b.at));

  const events: TimelineEvent[] = [{
    kind: "opened", at: pr.createdAt, actor: pr.author?.login ?? "ghost", title: "opened this pull request",
    detail: before ? `with ${before} ${before === 1 ? "commit" : "commits"}` : undefined,
  }];
  let commits = before;
  for (const e of raw) {
    const last = events[events.length - 1];
    if (e.kind === "commits") {
      commits++;
      if (last.kind === "commits" && last.actor === e.actor) {
        last.title = `${Number(/^\d+/.exec(last.title)![0]) + 1} commits`;
        last.detail = e.detail;
        if (e.commitList) last.commitList = [...(last.commitList ?? []), ...e.commitList];
        continue;
      }
    } else if (REVIEW_KINDS.includes(e.kind) && REVIEW_KINDS.includes(last.kind) && last.actor === e.actor) {
      // One round of review: keep the decisive state and add up the inline comments.
      if (e.kind !== "reviewed") { last.kind = e.kind; last.title = e.title; }
      last.comments = (last.comments ?? 0) + (e.comments ?? 0) || undefined;
      last.at = e.at;
      last.detail = e.detail ?? last.detail;
      last.newerCommits = e.detail ? e.newerCommits : last.newerCommits;
      continue;
    }
    events.push(e);
  }
  for (const e of events) if (bots.has(e.actor)) e.bot = true;
  return {
    events,
    commits,
    ci: pr.commits?.nodes?.[0]?.commit?.statusCheckRollup?.state ?? null,
    truncated: pr.timelineItems?.pageInfo?.hasNextPage === true,
  };
}

export async function loadTimeline(pr: PrRef): Promise<Timeline> {
  const r = await graphql<any>(QUERY, { owner: pr.owner, name: pr.repo, number: pr.number });
  return buildTimeline(r.data.repository.pullRequest);
}
