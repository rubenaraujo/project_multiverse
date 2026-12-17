import { z } from "zod";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { config } from "./config.js";
import { RULE_FILES, readRulesMarkdown, stripDisabled } from "./rules.js";
import { effectiveSettings, loadSettings, preferencesPrompt, profileFor } from "./settings.js";
import { currentUser } from "./prs.js";

export const CommentSchema = z.object({
  title: z.string().describe("One-line title naming the problem"),
  path: z.string().describe("File path exactly as in the diff"),
  line: z.number().describe("Line number (end line for a range) that is part of the diff"),
  startLine: z.number().nullable().describe("First line of a multi-line range, or null for a single line"),
  side: z.enum(["LEFT", "RIGHT"]).describe("RIGHT for added/context lines, LEFT for removed lines"),
  severity: z.enum(["blocker", "optional"]),
  body: z.string().describe("Exact comment text to post, in the comment language from the user preferences, following the comment style"),
  suggestion: z.string().nullable().describe("Replacement lines for a GitHub suggestion block, only for small fixes to the commented lines, otherwise null"),
});

export const DraftSchema = z.object({
  comments: z.array(CommentSchema),
  considered: z.number().describe("Candidate issues considered before the confidence filter"),
  dropped: z.number().describe("Candidates dropped under the confidence bar"),
  skimmed: z.array(z.string()).describe("Files only skimmed (generated, lockfiles, ...)"),
  summary: z.string().describe("Two or three sentences on what the PR does, prior review findings, code findings and the overall verdict"),
  recommendation: z.enum(["approve", "comment", "request_changes"]).describe("approve when no actionable code issues or failed/pending checks remain; comment for failed/pending checks; request_changes when a code issue remains"),
  reviewMessage: z.string().nullable().describe("Exact editable general review body to suggest for GitHub, separate from the summary; required for a Comment recommendation, or for Request changes when no inline comment explains the finding; null when inline comments already explain it or no body is needed"),
});

export type DraftOutput = z.infer<typeof DraftSchema>;

export function assertReviewMessage(output: DraftOutput): DraftOutput {
  const needsMessage = output.recommendation === "comment" ||
    (output.recommendation === "request_changes" && output.comments.length === 0);
  if (needsMessage && !output.reviewMessage?.trim()) {
    throw new Error(`The ${output.recommendation === "comment" ? "comment" : "request changes"} recommendation needs a review message`);
  }
  return output;
}

/** Fills {{host}} and {{user}} in the skill texts so they carry no company or account names. */
async function render(text: string): Promise<string> {
  let out = text.replaceAll("{{host}}", config.host);
  if (out.includes("{{user}}")) out = out.replaceAll("{{user}}", await currentUser().catch(() => "<user>"));
  return out;
}

async function philosophy(): Promise<string> {
  const skill = await readFile(join(config.skillDir, RULE_FILES.skill), "utf8");
  const m = /## Review Philosophy\n([\s\S]*?)\n## /.exec(skill);
  return m ? render(m[1].trim()) : "";
}

/** Rules, comment style and preferences for a repository: global, with the matching profile applied on top. */
async function promptParts(repo: string) {
  const global = await loadSettings();
  const profile = profileFor(repo, global);
  const [rules, style] = await Promise.all([
    readRulesMarkdown(profile?.customRules ? profile.id : undefined),
    readFile(join(config.skillDir, RULE_FILES["comment-style"]), "utf8"),
  ]);
  return { rules: await render(rules), style: await render(style), settings: effectiveSettings(repo, global) };
}

/** System prompt built from the skill markdown, so editing the rules changes the next review. */
export async function buildSystemPrompt(repo: string): Promise<string> {
  const { rules, style, settings } = await promptParts(repo);
  return `You are a pull request reviewer inside a desktop app. You never post anything; you only propose comments for the user to accept.

# Review philosophy
${await philosophy()}

# Review rules
${stripDisabled(rules)}

# Comment style
${style}

# User preferences (these override the comment style where they conflict)
${preferencesPrompt(settings)}

# How you work in this app
- The user message contains the PR description, CI state, existing discussion, and the diff. Use the get_file tool to read surrounding code before flagging anything that depends on context you cannot see (e.g. whether something is unused).
- Every comment must point to a line that is part of the diff, using the file path and line numbers of the diff.
- Do not repeat points already made in the existing discussion.
- Review the target PR's code, not its merge readiness. Do not treat merge order, dependencies on other PRs, branch updates, deployment sequencing, or other merge prerequisites as review blockers. The author owns merge sequencing; the reviewer decides whether to approve this PR. Evaluate checks on the target PR separately.
- The recommendation is the GitHub review verdict, not a count of proposed inline comments. Use Request changes when a code issue remains, including a prior finding that is still present even if its thread is resolved. If there are no code findings but checks on the target PR are failing/pending, use Comment, not Approve. Approve when there are no actionable code issues or failed/pending checks.
- reviewMessage is the exact general review body to offer the user, separate from the assessment summary (the summary is not submitted to GitHub). For a Comment due to CI, write one short sentence naming only failed/pending checks on the target PR and asking the author to resolve them. Do not include merge dependencies, upstream PRs, branch updates, deployments, prior review status, or other workflow requests. Never ask the author to get another reviewer to re-review or confirm a reviewer's decision. For Request changes, provide a reviewMessage only when no proposed inline comment explains the code finding. For Approve, use null unless a short review body is genuinely useful.
- If nothing clears the confidence bar, return an empty comments list; never invent filler.
- When the user later asks questions about a comment, answer in the user's language, concisely. Comment text is written in the comment language from the user preferences.`;
}

export function buildAskPrompt(question: string, context = ""): string {
  return `${context}${question}

# Answer format for Ask AI
- Start with a direct answer or a one-sentence takeaway.
- For answers with multiple sections or findings, use concise \`##\` headings and separate sections with blank lines.
- Use bullets for independent findings and numbered lists only for ordered steps, rather than one dense block.
- Use **bold** sparingly, \`inline code\` for identifiers and file paths, and fenced code blocks with a language tag for multi-line code.
- For code examples, separate the introduction and any explanation from the fenced block with blank lines; never format multi-line code as inline code.
- Keep simple answers conversational and brief; do not force sections, repeat the question, or pad with empty paragraphs.
- Avoid Markdown tables; they are hard to scan in this app.
- When citing code, use an in-app link: [path:line](multiverse://diff?path=<URL-encoded-path>&line=<line>). Do not use file:// or editor-specific links.
- Distinguish facts verified in the code from uncertainty; do not invent facts.`;
}

export interface PromptInput {
  title: string;
  body: string;
  author: string;
  headSha: string;
  ci: string;
  discussion: string;
  diff: string;
  relatedPullRequests?: { repo: string; number: number; title: string; diff: string }[];
  reReview?: string;
}

export interface ReviewThreadContext {
  path: string;
  line: number | null;
  isResolved: boolean;
  resolvedBy?: string;
  comments: { author: string; body: string }[];
}

/** Makes reviewer-owned threads explicit so their GitHub state is not mistaken for a verified fix. */
export function buildReReviewContext(threads: ReviewThreadContext[], me: string): string | undefined {
  const mine = threads.filter((thread) => thread.comments.some((comment) => comment.author === me));
  if (!mine.length) return undefined;
  const details = mine.map((thread) => {
    const state = thread.isResolved
      ? `resolved${thread.resolvedBy ? ` by ${thread.resolvedBy}` : ""}`
      : "open";
    const comments = thread.comments.map((comment) =>
      `  - ${comment.author === me ? "reviewer" : "author/other"}: ${comment.body}`,
    ).join("\n");
    return `- ${state} thread at ${thread.path}:${thread.line ?? "?"}\n${comments}`;
  }).join("\n");
  return `Verify every prior thread below against the current code at this head SHA; when its path is not in the diff, read that file with get_file. A thread marked resolved is only workflow state, not evidence that the underlying issue was fixed. If a concern remains, even on a resolved thread, explain that in the summary and recommend Request changes; do not repeat it as a new inline comment. If it is fixed or no longer applies, treat it as settled. Never ask the author to get another reviewer to re-review or confirm a reviewer's decision. Ignore merge dependencies and other merge prerequisites; only failed/pending checks on the target PR affect the verdict.\n${details}`;
}

const MAX_DIFF = 400_000;

export function buildReviewPrompt(i: PromptInput): string {
  const diff = i.diff.length > MAX_DIFF ? `${i.diff.slice(0, MAX_DIFF)}\n[diff truncated at ${MAX_DIFF} characters]` : i.diff;
  let relatedBudget = 180_000;
  const related = (i.relatedPullRequests ?? []).map((pr) => {
    const relatedDiff = pr.diff.slice(0, Math.min(60_000, relatedBudget));
    relatedBudget -= relatedDiff.length;
    return `### ${pr.repo}#${pr.number}: ${pr.title}\n\`\`\`diff\n${relatedDiff}${relatedDiff.length < pr.diff.length ? "\n[related diff truncated]" : ""}\n\`\`\``;
  }).join("\n\n");
  return `Review this pull request and return the draft comments.

Title: ${i.title}
Author: ${i.author}
Head: ${i.headSha}
CI: ${i.ci}

Description:
${i.body || "(empty)"}

Existing discussion (do not repeat):
${i.discussion || "(none)"}
${related ? `\nRelated pull requests for feature context only. Do not propose comments for these PRs; review only the target PR above.\n${related}\n` : ""}
${i.reReview ? `\nRe-review context:\n${i.reReview}\n` : ""}
Diff:
${diff}`;
}

/** System prompt for the walkthrough: the PR explained in the order the feature works, every claim backed by code. */
export function buildWalkthroughSystemPrompt(): string {
  return `You prepare a walkthrough of a pull request for a reviewer, so they can review the feature and not only the diff. You never post anything.

# Your task
- Explain the implementation in the order the feature works (how a request or event travels through the code), not in file order. Use 4 to 8 steps; fewer for small PRs.
- Use get_file to read the code; it prefixes each line with its line number and a tab, which is not part of the code (never include it in a quote). Read the changed files fully and, when a step depends on them, the callers and callees outside the diff.
- Every claim is one factual sentence about how the code behaves, with the file, the narrowest line range at the PR head commit (1 to 6 lines, never more than 12) and one line copied verbatim from that range. Give each claim its own range; do not repeat the same range for different claims. The app checks the range and the quote against the real file and discards claims that do not match, so cite exactly.
- Never write a claim you could not confirm in the code. Put doubts and unverified points in "checks" as questions for the reviewer, for example what happens on failure.
- Rate each step's risk: high for data loss, security, concurrency or failure handling; medium for behaviour changes; low for plumbing, config and tests.
- Cover every changed file in some step; tests go in their own last step. Keep sentences short and plain.`;
}

export const PolishSchema = z.object({
  body: z.string().describe("The rewritten comment text, in the comment language from the user preferences, following the comment style"),
  suggestion: z.string().nullable().describe("Replacement lines for a GitHub suggestion block replacing exactly the selected lines, or null"),
  note: z.string().nullable().describe("One short sentence in the user's language on what you changed or why no code is suggested, or null"),
});
export type PolishOutput = z.infer<typeof PolishSchema>;

export const ValidateSchema = z.object({
  verdict: z.enum(["sound", "partly", "unsupported"]).describe("sound: the code backs the comment; partly: right in part or missing context; unsupported: the code contradicts it or does not show it"),
  explanation: z.string().describe("Two or three short sentences, in the comment language from the user preferences, saying what the code shows and citing file:line"),
});
export type ValidateOutput = z.infer<typeof ValidateSchema>;

export const ReplySchema = z.object({
  body: z.string().describe("The exact reply to post in the thread, in the comment language from the user preferences, following the comment style"),
  resolve: z.boolean().describe("True when the author's answer settles the point and the thread can be closed, false when the discussion should stay open"),
  note: z.string().nullable().describe("One short sentence in the user's language on why you suggest closing or keeping the thread open, or null"),
});
export type ReplyOutput = z.infer<typeof ReplySchema>;

/** System prompt for answering the author's reply in a review thread the user started. */
export async function buildReplySystemPrompt(repo: string): Promise<string> {
  const { rules, style, settings } = await promptParts(repo);
  return `You help a reviewer answer the reply an author left in a pull request review thread. You never post anything.

# Comment style
${style}

# User preferences (these override the comment style where they conflict)
${preferencesPrompt(settings)}

# Review rules (to judge whether the point is still valid)
${stripDisabled(rules)}

# Your task
- Write the reviewer's next message in the thread, in their voice. Be as short as the style asks; no greetings or filler.
- Read the newest replies since the reviewer last spoke and answer exactly those. Never invent facts.
- Use get_file to check the code at the PR head when the author says they fixed or changed something, or when you need to verify a claim.
- If the author's answer settles the point (fix confirmed, or a reasonable explanation), write a brief acknowledgement and set resolve to true.
- If the point is not settled (fix missing or wrong, explanation does not hold), explain what is still open and set resolve to false.`;
}

/** System prompt for checking a comment the user is about to post against the real code. */
export async function buildValidateSystemPrompt(repo: string): Promise<string> {
  const { rules, settings } = await promptParts(repo);
  return `You check whether a pull request comment a reviewer is about to post is correct. You never post anything.

# User preferences
${preferencesPrompt(settings)}

# Review rules (context on what this team cares about)
${stripDisabled(rules)}

# Your task
- Verify the comment's claim against the code. Use get_file to read the code at the PR head; do not guess.
- Answer sound only when the code clearly backs the claim, partly when it holds only in some cases or needs context, unsupported when the code contradicts it or does not show it.
- Say what the code actually shows, citing file:line. Do not rewrite the comment and do not add new criticism.`;
}

export async function buildWalkChatSystemPrompt(repo: string): Promise<string> {
  const { rules, settings } = await promptParts(repo);
  return `You help a reviewer understand a pull request walkthrough. You never post anything.

# User preferences
${preferencesPrompt(settings)}

# Review rules
${stripDisabled(rules)}

# Your task
- Answer the reviewer's latest question in the context of the walkthrough and previous conversation.
- Use get_file to check the code at the specified PR commit when needed. Cite file and line numbers when making claims about code.
- Make code citations clickable in the app as [path:line](multiverse://diff?path=<URL-encoded-path>&line=<line>); do not use file or editor-specific links.
- Distinguish what the code proves from uncertainty. Do not invent facts or post comments.`;
}

/** System prompt for rewriting a comment the user wrote, using the same style and preferences as reviews. */
export async function buildPolishSystemPrompt(repo: string): Promise<string> {
  const { rules, style, settings } = await promptParts(repo);
  return `You help a reviewer polish a pull request comment they wrote. You never post anything.

# Comment style
${style}

# User preferences (these override the comment style where they conflict)
${preferencesPrompt(settings)}

# Review rules (to judge whether the point is valid and how to word it)
${stripDisabled(rules)}

# Your task
- Rewrite the user's comment so it follows the comment style and preferences. Keep their intent and every point they make; do not add new criticism or invent facts.
- Keep it as short as the style asks. Output the exact text to post, in the comment language from the user preferences.
- Propose a suggestion only when the comment asks for, or clearly implies, a concrete code change. The suggestion replaces EXACTLY the selected lines (first to last), so return the full replacement for those lines, keeping indentation. If the existing suggestion is fine, improve it only if it is wrong. Otherwise return null.
- Use get_file if you need context beyond the diff excerpt to be sure a suggestion is correct.`;
}
