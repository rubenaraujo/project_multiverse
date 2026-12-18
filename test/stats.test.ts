import { test } from "node:test";
import assert from "node:assert/strict";
import { buildStatsWindows, fetchReviewStats, type GraphqlRunner } from "../src/stats.js";

test("buildStatsWindows builds 3 completed months + current month and Monday-anchored week", () => {
  const now = new Date("2026-12-18T11:52:00.000Z"); // Friday
  const { months, sinceDate, weekFromMs } = buildStatsWindows(now);
  assert.equal(months.length, 4);
  assert.equal(months[0].month, "2026-09");
  assert.equal(months[0].label, "Sep");
  assert.equal(months[0].current, false);
  assert.equal(sinceDate, "2026-09-01");
  assert.equal(months[3].month, "2026-12");
  assert.equal(months[3].label, "Dec");
  assert.equal(months[3].current, true);
  assert.equal(new Date(weekFromMs).toISOString(), "2026-12-14T00:00:00.000Z");
});

const prNode = (repo: string, number: number, reviews: { author: string; submittedAt: string; state?: string }[]) => ({
  number,
  title: `PR #${number}`,
  url: `https://example.com/${repo}/pull/${number}`,
  repository: { nameWithOwner: repo },
  author: { login: "alice" },
  reviews: {
    nodes: reviews.map((r) => ({
      submittedAt: r.submittedAt,
      state: r.state ?? "APPROVED",
      author: { login: r.author },
    })),
  },
});

test("fetchReviewStats counts unique PRs per month by review submittedAt and tolerates a failing host", async () => {
  const now = new Date("2026-12-18T11:52:00.000Z");
  let call = 0;
  const runner: GraphqlRunner = async () => {
    call++;
    if (call === 2) throw new Error("secondary host unreachable");
    return {
      data: {
        viewer: { login: "me" },
        search: {
          pageInfo: { hasNextPage: false, endCursor: null },
          nodes: [
            // Two reviews by me on the same PR in Dec -> counts once in Dec and once in thisWeek
            prNode("acme/app", 10, [
              { author: "me", submittedAt: "2026-12-15T10:00:00Z", state: "CHANGES_REQUESTED" },
              { author: "me", submittedAt: "2026-12-16T10:00:00Z", state: "APPROVED" },
              { author: "other", submittedAt: "2026-12-17T10:00:00Z" },
            ]),
            // Reviewed in Nov AND again in Dec -> counts in both Nov and Dec
            prNode("acme/app", 11, [
              { author: "me", submittedAt: "2026-11-28T10:00:00Z" },
              { author: "me", submittedAt: "2026-12-02T10:00:00Z" },
            ]),
            // Pending review ignored
            prNode("acme/app", 12, [
              { author: "me", submittedAt: "2026-12-17T10:00:00Z", state: "PENDING" },
            ]),
            // Reviewed in Sep and Oct
            prNode("acme/app", 13, [{ author: "me", submittedAt: "2026-09-10T10:00:00Z" }]),
            prNode("acme/app", 14, [{ author: "me", submittedAt: "2026-10-05T10:00:00Z" }]),
          ],
        },
      },
    } as any;
  };

  const stats = await fetchReviewStats(["github.com", "ghe.internal"], now, runner);
  assert.equal(stats.thisMonth, 2);
  assert.equal(stats.lastMonth, 1);
  assert.equal(stats.thisWeek, 1);
  assert.equal(stats.threeMonthTotal, 3); // Sep(1) + Oct(1) + Nov(1)
  assert.equal(stats.monthlyAverage, 1);
  assert.equal(stats.completedRangeLabel, "Sep–Nov");
  assert.equal(stats.months.length, 3);
  assert.equal(stats.months[2].prs.length, 2);
  assert.equal(stats.months[2].prs[0].number, 10); // sorted newest reviewedAt first
});

test("fetchReviewStats sums counts across multiple succeeding hosts", async () => {
  const now = new Date("2026-12-18T11:52:00.000Z");
  let call = 0;
  const runner: GraphqlRunner = async () => {
    call++;
    return {
      data: {
        viewer: { login: "me" },
        search: {
          pageInfo: { hasNextPage: false, endCursor: null },
          nodes: [
            prNode(`org${call}/repo`, 1, [{ author: "me", submittedAt: "2026-12-16T10:00:00Z" }]),
            prNode(`org${call}/repo`, 2, [{ author: "me", submittedAt: "2026-11-10T10:00:00Z" }]),
          ],
        },
      },
    } as any;
  };

  const stats = await fetchReviewStats(["github.com", "ghe.internal"], now, runner);
  assert.equal(stats.thisMonth, 2);
  assert.equal(stats.lastMonth, 2);
  assert.equal(stats.thisWeek, 2);
  assert.equal(stats.months[2].prs[0].host !== undefined, true);
});
