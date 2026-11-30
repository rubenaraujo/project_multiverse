import { graphql } from "./gh.js";
import { loadSettings } from "./settings.js";

export interface ThreadActionResult { dryRun: boolean }

const REPLY = `mutation($id: ID!, $body: String!) { addPullRequestReviewThreadReply(input: {pullRequestReviewThreadId: $id, body: $body}) { comment { id } } }`;
const RESOLVE = `mutation($id: ID!) { resolveReviewThread(input: {threadId: $id}) { thread { id } } }`;
const UNRESOLVE = `mutation($id: ID!) { unresolveReviewThread(input: {threadId: $id}) { thread { id } } }`;

/** Writes to GitHub only when posting is allowed, like submitting a review. */
async function dryRun(): Promise<boolean> {
  return !(await loadSettings()).allowPosting;
}

export async function setThreadResolved(id: string, resolved: boolean): Promise<ThreadActionResult> {
  if (await dryRun()) return { dryRun: true };
  await graphql(resolved ? RESOLVE : UNRESOLVE, { id });
  return { dryRun: false };
}

export async function replyToThread(id: string, body: string, resolve: boolean): Promise<ThreadActionResult> {
  const text = body.trim();
  if (!text) throw new Error("Write a reply first");
  if (await dryRun()) return { dryRun: true };
  await graphql(REPLY, { id, body: text });
  if (resolve) await graphql(RESOLVE, { id });
  return { dryRun: false };
}
