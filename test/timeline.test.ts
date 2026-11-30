import { test } from "node:test";
import assert from "node:assert/strict";
import { buildTimeline } from "../src/timeline.js";

const commit = (who: string, at: string, msg: string) => ({ __typename: "PullRequestCommit", commit: { messageHeadline: msg, committedDate: at, author: { user: { login: who } } } });

test("folds consecutive commits by one author and keeps the order", () => {
  const t = buildTimeline({
    createdAt: "2026-01-01T10:00:00Z", author: { login: "ana" },
    commits: { nodes: [{ commit: { statusCheckRollup: { state: "FAILURE" } } }] },
    timelineItems: { pageInfo: { hasNextPage: true }, nodes: [
      commit("ana", "2026-01-01T09:00:00Z", "local work"),
      commit("ana", "2026-01-01T10:01:00Z", "one"),
      commit("ana", "2026-01-01T10:02:00Z", "two"),
      { __typename: "PullRequestReview", state: "APPROVED", submittedAt: "2026-01-02T09:00:00Z", body: "", author: { login: "rui" }, comments: { totalCount: 2 } },
      { __typename: "PullRequestReview", state: "PENDING", submittedAt: null, author: { login: "me" }, comments: { totalCount: 0 } },
      { __typename: "PullRequestReview", state: "COMMENTED", submittedAt: "2026-01-02T09:30:00Z", body: "", author: { login: "me" }, comments: { totalCount: 0 } },
      { __typename: "PullRequestReview", state: "COMMENTED", submittedAt: "2026-01-02T09:40:00Z", body: "", author: { login: "me" }, comments: { totalCount: 1 } },
      { __typename: "PullRequestReview", state: "COMMENTED", submittedAt: "2026-01-02T09:41:00Z", body: "", author: { login: "me" }, comments: { totalCount: 2 } },
      { __typename: "PullRequestReview", state: "CHANGES_REQUESTED", submittedAt: "2026-01-02T09:50:00Z", body: "no", author: { login: "me" }, comments: { totalCount: 0 } },
      { __typename: "PullRequestReview", state: "COMMENTED", submittedAt: "2026-01-02T09:55:00Z", body: "", author: { login: "me" }, comments: { totalCount: 2 } },
      commit("rui", "2026-01-02T10:00:00Z", "fix"),
    ] },
  });
  assert.deepEqual(t.events.map((e) => [e.kind, e.title]), [["opened", "opened this pull request"], ["commits", "2 commits"], ["approved", "approved"], ["changes", "requested changes"], ["commits", "1 commit"]]);
  assert.equal(t.events[0].detail, "with 1 commit");
  assert.equal(t.commits, 4);
  assert.equal(t.events[1].detail, "two");
  assert.equal(t.events[3].comments, 5);
  assert.equal(t.events[3].detail, undefined);
  assert.equal(t.events[2].comments, 2);
  assert.equal(t.ci, "FAILURE");
  assert.equal(t.truncated, true);
});

test("shows what a force-push changed and keeps rebased commits after the review", () => {
  const t = buildTimeline({
    createdAt: "2026-01-01T10:00:00Z", author: { login: "ana" }, commits: { nodes: [] },
    timelineItems: { pageInfo: { hasNextPage: false }, nodes: [
      { __typename: "PullRequestReview", state: "CHANGES_REQUESTED", submittedAt: "2026-01-02T09:00:00Z", body: "x", author: { login: "me" }, comments: { totalCount: 0 }, commit: { abbreviatedOid: "aaa1111" } },
      { __typename: "HeadRefForcePushedEvent", createdAt: "2026-01-03T09:00:00Z", actor: { login: "ana" }, beforeCommit: { abbreviatedOid: "aaa1111" }, afterCommit: { abbreviatedOid: "bbb2222", messageHeadline: "rebase" } },
      commit("ana", "2025-12-30T09:00:00Z", "old dated rebased commit"),
    ] },
  });
  assert.deepEqual(t.events.map((e) => e.kind), ["opened", "changes", "forcePush", "commits"]);
  assert.equal(t.events[1].detail, "on aaa1111");
  assert.equal(t.events[2].detail, "aaa1111 → bbb2222 · rebase");
});

test("a review on an earlier commit says how many commits came after it", () => {
  const c = (oid: string, at: string) => ({ __typename: "PullRequestCommit", commit: { abbreviatedOid: oid, messageHeadline: oid, committedDate: at, author: { user: { login: "ana" } } } });
  const review = (at: string, oid: string, who: string, state = "CHANGES_REQUESTED") => ({ __typename: "PullRequestReview", state, submittedAt: at, body: "x", author: { login: who }, comments: { totalCount: 1 }, commit: { abbreviatedOid: oid } });
  const t = buildTimeline({
    createdAt: "2026-01-01T10:00:00Z", author: { login: "ana" },
    timelineItems: { pageInfo: { hasNextPage: false }, nodes: [
      c("aaa1111", "2026-01-01T10:01:00Z"), c("bbb2222", "2026-01-01T11:00:00Z"), c("ccc3333", "2026-01-01T12:00:00Z"),
      review("2026-01-01T13:00:00Z", "aaa1111", "eve"),
      review("2026-01-01T13:30:00Z", "ccc3333", "me", "APPROVED"),
      review("2026-01-01T14:00:00Z", "zzz9999", "bob"),
      review("2026-01-01T11:30:00Z", "bbb2222", "early"),
    ] },
  });
  const by = (who: string) => t.events.find((e) => e.actor === who)!;
  assert.equal(by("eve").newerCommits, 2);
  assert.equal(by("me").newerCommits, undefined);
  assert.equal(by("bob").newerCommits, undefined);
  // ccc3333 did not exist yet when "early" was submitted
  assert.equal(by("early").newerCommits, undefined);
});

test("events by GitHub Apps are flagged as bots", () => {
  const t = buildTimeline({
    createdAt: "2026-01-01T10:00:00Z", author: { login: "ana" },
    timelineItems: { pageInfo: { hasNextPage: false }, nodes: [
      { __typename: "IssueComment", createdAt: "2026-01-01T11:00:00Z", author: { login: "ci-app", __typename: "Bot" } },
      { __typename: "IssueComment", createdAt: "2026-01-01T12:00:00Z", author: { login: "bob", __typename: "User" } },
    ] },
  });
  assert.equal(t.events.find((e) => e.actor === "ci-app")!.bot, true);
  assert.equal(t.events.find((e) => e.actor === "bob")!.bot, undefined);
});
