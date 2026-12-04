import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import { config } from "./config.js";
import { logError } from "./log.js";

export interface Instruction {
  id: string;
  text: string;
  enabled: boolean;
}

export interface Sources {
  /** PRs where my review is requested directly. */
  reviewRequested: boolean;
  /** PRs requested from a team I belong to (needs the read:org scope). */
  myTeams: boolean;
  assigned: boolean;
  /** PRs I already reviewed once, when they get new commits. */
  reviewedBefore: boolean;
  includeDrafts: boolean;
  /** Hide a PR once I reviewed its latest commit or commented after it. */
  skipIfActed: boolean;
  /** Only these organizations/owners; empty means all. */
  orgs: string[];
  /** Extra GitHub search qualifiers adding more candidates, e.g. "label:urgent org:acme". */
  extraQuery: string;
  /** Max PRs per search (10-200). */
  limit: number;
}

export interface StyleOverride {
  strictness?: Settings["strictness"];
  tone?: Settings["tone"];
  length?: Settings["length"];
  language?: string;
  maxComments?: number;
  suggestionBlocks?: boolean;
  model?: string;
  writingModel?: string;
}

/** Rules and style applied to PRs of repositories matching a pattern; everything not set is inherited. */
export interface Profile {
  id: string;
  name: string;
  // Globs on "owner/repo", e.g. acme/* or api-*.
  patterns: string[];
  style: StyleOverride;
  /** Extra instructions added to the global ones. */
  instructions: Instruction[];
  /** True when the profile has its own review rules instead of the global ones. */
  customRules: boolean;
}

export interface Settings {
  /** GitHub host to work with; empty means the first signed-in host reported by gh. */
  host: string;
  /** Other hosts searched in addition to the main one. */
  extraHosts: string[];
  /** Repositories (owner/name, lowercase) whose PRs are hidden from the list. */
  ignoredRepos: string[];
  /** Authors (login, lowercase) whose PRs are hidden, e.g. bots. */
  ignoredAuthors: string[];
  /** Regex used to extract a ticket key from a PR title. */
  ticketRegex: string;
  /** Per-repository ticket regexes, keyed by lowercase "owner/repo". */
  ticketRegexByRepo: Record<string, string>;
  /** Look for PRs waiting for me automatically; when off, only the refresh button looks. */
  autoRefresh: boolean;
  pollSeconds: number;
  /** How many PR reviews the app runs at once when reviewing several. */
  parallelReviews: number;
  model: string;
  /** Model for rewrite, check and reply drafting; "same" follows the review model. */
  writingModel: string;
  strictness: "strict" | "balanced" | "thorough";
  /** 0 means no limit. */
  maxComments: number;
  tone: "friendly" | "neutral" | "direct";
  length: "brief" | "detailed";
  language: string;
  suggestionBlocks: boolean;
  instructions: Instruction[];
  allowPosting: boolean;
  sources: Sources;
  profiles: Profile[];
}

export const DEFAULT_SOURCES: Sources = {
  reviewRequested: true, myTeams: true, assigned: true, reviewedBefore: true,
  includeDrafts: false, skipIfActed: true, orgs: [], extraQuery: "", limit: 100,
};

export const DEFAULTS: Settings = {
  host: "",
  extraHosts: [],
  ignoredRepos: [],
  ignoredAuthors: [],
  ticketRegex: String.raw`\b[A-Z][A-Z0-9]+-\d+\b`,
  ticketRegexByRepo: {},
  autoRefresh: true,
  pollSeconds: 120,
  parallelReviews: 2,
  model: config.model,
  writingModel: "same",
  strictness: "balanced",
  maxComments: 0,
  tone: "friendly",
  length: "brief",
  language: "English",
  suggestionBlocks: true,
  instructions: [],
  allowPosting: config.allowPosting,
  sources: DEFAULT_SOURCES,
  profiles: [],
};

const file = () => join(config.dataDir, "settings.json");

const REPO = /^[\w.-]+\/[\w.-]+$/;
const LOGIN = /^[\w.\[\]-]+$/;

function list(input: unknown, re: RegExp): string[] {
  if (!Array.isArray(input)) return [];
  const seen = new Set<string>();
  for (const r of input) {
    const v = String(r).trim().toLowerCase();
    if (re.test(v)) seen.add(v);
  }
  return [...seen].sort();
}

export const normalize = (input: unknown) => list(input, REPO);

const pick = <T extends string>(v: unknown, allowed: readonly T[], fallback: T): T =>
  allowed.includes(v as T) ? (v as T) : fallback;

export const HOST = /^[a-z0-9.-]+(:\d+)?$/i;
const ORG = /^[\w.-]+$/;
const PATTERN = /^[\w.*?-]+\/[\w.*?-]+$/;
const flag = (v: unknown, fallback: boolean) => (v === undefined ? fallback : v === true);

function validTicketRegex(value: string): boolean {
  if (value.length > 200) return false;
  try { new RegExp(value, "i"); return true; } catch { return false; }
}

function sanitizeTicketRegexByRepo(input: unknown): Record<string, string> {
  if (!input || typeof input !== "object" || Array.isArray(input)) return {};
  const overrides: Record<string, string> = {};
  for (const [repo, raw] of Object.entries(input).slice(0, 100)) {
    const key = repo.trim().toLowerCase();
    if (REPO.test(key) && typeof raw === "string" && validTicketRegex(raw)) overrides[key] = raw;
  }
  return overrides;
}

/** Returns the first ticket key in a PR title using its repository override, if configured. */
export function ticketKeyFor(
  pr: { repo: string; title: string },
  settings: Pick<Settings, "ticketRegex" | "ticketRegexByRepo">,
): string | undefined {
  const pattern = settings.ticketRegexByRepo[pr.repo.toLowerCase()] ?? settings.ticketRegex;
  if (!pattern) return undefined;
  const match = new RegExp(pattern, "i").exec(pr.title.slice(0, 1_000));
  return match?.[0].toUpperCase();
}

function sanitizeInstructions(input: unknown): Instruction[] {
  if (!Array.isArray(input)) return [];
  return input
    .filter((i: any) => i && typeof i.text === "string" && i.text.trim())
    .slice(0, 50)
    .map((i: any) => ({ id: typeof i.id === "string" && i.id ? i.id : randomUUID(), text: i.text.trim().slice(0, 500), enabled: i.enabled !== false }));
}

export function sanitizeSources(raw: any): Sources {
  const s = raw && typeof raw === "object" ? raw : {};
  const d = DEFAULT_SOURCES;
  return {
    reviewRequested: flag(s.reviewRequested, d.reviewRequested),
    myTeams: flag(s.myTeams, d.myTeams),
    assigned: flag(s.assigned, d.assigned),
    reviewedBefore: flag(s.reviewedBefore, d.reviewedBefore),
    includeDrafts: flag(s.includeDrafts, d.includeDrafts),
    skipIfActed: flag(s.skipIfActed, d.skipIfActed),
    orgs: list(s.orgs, ORG),
    extraQuery: typeof s.extraQuery === "string" ? s.extraQuery.replace(/\s+/g, " ").trim().slice(0, 300) : "",
    limit: Math.min(200, Math.max(10, Math.round(Number(s.limit)) || d.limit)),
  };
}

function sanitizeStyle(raw: any): StyleOverride {
  const s = raw && typeof raw === "object" ? raw : {};
  const out: StyleOverride = {};
  if (["strict", "balanced", "thorough"].includes(s.strictness)) out.strictness = s.strictness;
  if (["friendly", "neutral", "direct"].includes(s.tone)) out.tone = s.tone;
  if (["brief", "detailed"].includes(s.length)) out.length = s.length;
  if (typeof s.language === "string" && s.language.trim()) out.language = s.language.trim().slice(0, 40);
  if (s.maxComments !== undefined && s.maxComments !== null && Number.isFinite(Number(s.maxComments))) out.maxComments = Math.min(50, Math.max(0, Math.round(Number(s.maxComments))));
  if (typeof s.suggestionBlocks === "boolean") out.suggestionBlocks = s.suggestionBlocks;
  if (typeof s.model === "string" && s.model.trim()) out.model = s.model.trim();
  if (typeof s.writingModel === "string" && s.writingModel.trim()) out.writingModel = s.writingModel.trim();
  return out;
}

export function sanitizeProfiles(input: unknown): Profile[] {
  if (!Array.isArray(input)) return [];
  return input
    .filter((p: any) => p && typeof p.name === "string" && p.name.trim())
    .slice(0, 30)
    .map((p: any) => ({
      id: typeof p.id === "string" && /^[\w-]{1,64}$/.test(p.id) ? p.id : randomUUID(),
      name: p.name.trim().slice(0, 60),
      patterns: [...new Set<string>((Array.isArray(p.patterns) ? p.patterns : []).map((x: unknown) => String(x).trim().toLowerCase()).filter((x: string) => PATTERN.test(x)))],
      style: sanitizeStyle(p.style),
      instructions: sanitizeInstructions(p.instructions),
      customRules: p.customRules === true,
    }));
}

/** Validates untrusted input (disk or API) against the schema, filling gaps from the defaults. */
export function sanitize(raw: any): Settings {
  const s = raw && typeof raw === "object" ? raw : {};
  const d = DEFAULTS;
  const instructions = s.instructions === undefined ? d.instructions : sanitizeInstructions(s.instructions);
  return {
    host: typeof s.host === "string" && HOST.test(s.host.trim()) ? s.host.trim().toLowerCase() : "",
    extraHosts: list(s.extraHosts, HOST).filter((h) => h !== (typeof s.host === "string" ? s.host.trim().toLowerCase() : "")),
    ignoredRepos: list(s.ignoredRepos, REPO),
    ignoredAuthors: list(s.ignoredAuthors, LOGIN),
    ticketRegex: typeof s.ticketRegex === "string" && validTicketRegex(s.ticketRegex) ? s.ticketRegex : d.ticketRegex,
    ticketRegexByRepo: sanitizeTicketRegexByRepo(s.ticketRegexByRepo),
    autoRefresh: s.autoRefresh !== false,
    pollSeconds: Math.min(3600, Math.max(30, Math.round(Number(s.pollSeconds)) || d.pollSeconds)),
    parallelReviews: Math.min(4, Math.max(1, Math.round(Number(s.parallelReviews)) || d.parallelReviews)),
    model: typeof s.model === "string" && s.model.trim() ? s.model.trim() : d.model,
    writingModel: typeof s.writingModel === "string" && s.writingModel.trim() ? s.writingModel.trim() : d.writingModel,
    strictness: pick(s.strictness, ["strict", "balanced", "thorough"], d.strictness),
    maxComments: Math.min(50, Math.max(0, Math.round(Number(s.maxComments)) || 0)),
    tone: pick(s.tone, ["friendly", "neutral", "direct"], d.tone),
    length: pick(s.length, ["brief", "detailed"], d.length),
    language: typeof s.language === "string" && s.language.trim() ? s.language.trim().slice(0, 40) : d.language,
    suggestionBlocks: s.suggestionBlocks !== false,
    instructions,
    allowPosting: s.allowPosting === undefined ? d.allowPosting : s.allowPosting === true,
    sources: sanitizeSources(s.sources),
    profiles: sanitizeProfiles(s.profiles),
  };
}

export async function loadSettings(): Promise<Settings> {
  let contents: string;
  try {
    contents = await readFile(file(), "utf8");
  } catch (e) {
    if ((e as NodeJS.ErrnoException).code === "ENOENT") return sanitize({});
    logError("settings.read_failed", e);
    return sanitize({});
  }
  try { return sanitize(JSON.parse(contents)); }
  catch (e) {
    logError("settings.parse_failed", e);
    return sanitize({});
  }
}

export async function saveSettings(input: unknown): Promise<Settings> {
  const clean = sanitize(input);
  await mkdir(config.dataDir, { recursive: true });
  const tmp = `${file()}.tmp`;
  await writeFile(tmp, JSON.stringify(clean, null, 2));
  await rename(tmp, file());
  return clean;
}

export const filterIgnored = <T extends { repo: string; author?: string }>(prs: T[], s: Pick<Settings, "ignoredRepos"> & Partial<Pick<Settings, "ignoredAuthors">>) =>
  prs.filter((p) => !s.ignoredRepos.includes(p.repo.toLowerCase()) && !(p.author && s.ignoredAuthors?.includes(p.author.toLowerCase())));

/** Prompt section derived from the preferences. These take precedence over the base comment style. */
export function preferencesPrompt(s: Settings): string {
  const strict = {
    strict: "Only report issues you are highly confident are real and that matter. When in doubt, leave it out.",
    balanced: "Report issues you are reasonably confident about. Skip speculation.",
    thorough: "Be thorough: also report moderate-confidence issues, but label doubtful ones as Optional.",
  }[s.strictness];
  const tone = {
    friendly: "Keep the friendly, teammate tone described in the comment style.",
    neutral: "Use a neutral, professional tone. Keep it polite but without casual phrasing.",
    direct: "Be direct and concise. State the issue and the fix without softening phrases, but stay respectful.",
  }[s.tone];
  const lines = [
    `Comment language: write every comment, summary and reply posted to the PR in ${s.language} (overrides the language rule in the comment style).`,
    strict,
    tone,
    s.length === "brief" ? "Keep each comment to one or two sentences." : "Comments may include a short rationale and context when it helps the author.",
    s.suggestionBlocks ? "Use GitHub suggestion blocks for small fixes to the commented lines." : "Do not use suggestion blocks; describe the fix in words or a plain code snippet.",
    s.maxComments > 0 ? `Propose at most ${s.maxComments} comments; keep the most important ones.` : "",
    ...s.instructions.filter((i) => i.enabled).map((i) => i.text),
  ].filter(Boolean);
  return lines.map((l) => `- ${l}`).join("\n");
}

const globToRegExp = (g: string) => new RegExp(`^${g.replace(/[.+^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\?/g, ".")}$`, "i");

/** The first profile whose pattern matches "owner/repo", if any. */
export function profileFor(repo: string, s: Pick<Settings, "profiles">): Profile | undefined {
  return s.profiles.find((p) => p.patterns.some((g) => globToRegExp(g).test(repo)));
}

/** Global settings with the matching profile's style and instructions applied on top. */
export function effectiveSettings(repo: string, s: Settings): Settings {
  const p = profileFor(repo, s);
  if (!p) return s;
  return { ...s, ...p.style, instructions: [...s.instructions, ...p.instructions] };
}
