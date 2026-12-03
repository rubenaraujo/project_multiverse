import { XMLBuilder, XMLParser } from "fast-xml-parser";
import { loadSettings, sanitize, saveSettings, type Settings } from "./settings.js";
import { readRuleSections, writeRuleSections, type RuleSection } from "./rules.js";
import { DEFAULT_SOURCES } from "./settings.js";

const ROOT = "pr-review-config";
const VERSION = 1;

// Posting permission is deliberately not transferable: an imported file must never enable writing to GitHub.
type Portable = Omit<Settings, "allowPosting" | "host" | "extraHosts">;

const asArray = <T>(v: T | T[] | undefined): T[] => (v === undefined ? [] : Array.isArray(v) ? v : [v]);
const text = (v: unknown): string => (typeof v === "object" && v !== null ? String((v as any)["#text"] ?? "") : String(v ?? ""));

const sectionsXml = (sections: RuleSection[]) => ({
  section: sections.map((sec) => ({
    "@_kind": sec.kind,
    "@_title": sec.title,
    ...(sec.note ? { note: sec.note } : {}),
    rule: sec.items.map((i) => ({ "@_enabled": String(i.enabled), "#text": i.text })),
  })),
});

const instructionsXml = (list: Settings["instructions"]) => ({ instruction: list.map((i) => ({ "@_id": i.id, "@_enabled": String(i.enabled), "#text": i.text })) });

function parseSections(node: any): RuleSection[] {
  const sections: RuleSection[] = asArray(node?.section).map((sec: any) => ({
    kind: sec["@_kind"] === "skip" ? "skip" : "focus",
    title: String(sec["@_title"] ?? "").trim().slice(0, 120),
    note: text(sec.note).trim().slice(0, 500),
    items: asArray(sec.rule)
      .map((r: any) => ({ text: text(r).trim().slice(0, 1000), enabled: r["@_enabled"] !== "false" }))
      .filter((r) => r.text),
  }));
  if (sections.some((sec) => sec.kind === "focus" && !sec.title)) throw new Error("Every rule section needs a title");
  if (sections.filter((sec) => sec.kind === "skip").length > 1) throw new Error("Only one skip section is allowed");
  return sections;
}

const parseInstructions = (node: any) => asArray(node?.instruction).map((i: any) => ({ id: i["@_id"], text: text(i), enabled: i["@_enabled"] !== "false" }));

export async function exportXml(): Promise<string> {
  const { allowPosting: _a, host: _h, extraHosts: _e, ...s } = await loadSettings();
  const sections = await readRuleSections();
  const profiles = await Promise.all(
    s.profiles.map(async (p) => ({
      "@_id": p.id,
      "@_name": p.name,
      "@_customRules": String(p.customRules),
      patterns: { pattern: p.patterns },
      style: Object.fromEntries(Object.entries(p.style).filter(([, v]) => v !== undefined).map(([k, v]) => [k, String(v)])),
      instructions: instructionsXml(p.instructions),
      ...(p.customRules ? { rules: sectionsXml(await readRuleSections(p.id)) } : {}),
    })),
  );
  const doc = {
    "?xml": { "@_version": "1.0", "@_encoding": "UTF-8" },
    [ROOT]: {
      "@_version": VERSION,
      settings: {
        ignoredRepos: { repo: s.ignoredRepos },
        ignoredAuthors: { author: s.ignoredAuthors },
        ticketRegex: s.ticketRegex,
        ticketRegexByRepo: {
          override: Object.entries(s.ticketRegexByRepo).map(([repo, regex]) => ({ "@_repo": repo, "#text": regex })),
        },
        autoRefresh: s.autoRefresh,
        pollSeconds: s.pollSeconds,
        parallelReviews: s.parallelReviews,
        model: s.model,
        strictness: s.strictness,
        maxComments: s.maxComments,
        tone: s.tone,
        length: s.length,
        language: s.language,
        suggestionBlocks: s.suggestionBlocks,
        instructions: instructionsXml(s.instructions),
      },
      sources: {
        ...Object.fromEntries(Object.entries(s.sources).filter(([k]) => k !== "orgs").map(([k, v]) => [k, String(v)])),
        orgs: { org: s.sources.orgs },
      },
      profiles: { profile: profiles },
      rules: sectionsXml(sections),
    },
  };
  const builder = new XMLBuilder({ ignoreAttributes: false, format: true, suppressEmptyNode: true, suppressBooleanAttributes: false });
  return builder.build(doc) as string;
}

function parseSources(n: any) {
  const bool = (v: unknown, d: boolean) => (v === undefined ? d : String(v) === "true");
  const d = DEFAULT_SOURCES;
  return {
    reviewRequested: bool(n.reviewRequested, d.reviewRequested),
    myTeams: bool(n.myTeams, d.myTeams),
    assigned: bool(n.assigned, d.assigned),
    reviewedBefore: bool(n.reviewedBefore, d.reviewedBefore),
    includeDrafts: bool(n.includeDrafts, d.includeDrafts),
    skipIfActed: bool(n.skipIfActed, d.skipIfActed),
    orgs: asArray(n.orgs?.org).map(text),
    extraQuery: text(n.extraQuery),
    limit: Number(n.limit ?? d.limit),
  };
}

function parseStyle(n: any) {
  const out: Record<string, unknown> = {};
  if (!n) return out;
  for (const k of ["strictness", "tone", "length", "language", "model"]) if (n[k] !== undefined) out[k] = text(n[k]);
  if (n.maxComments !== undefined) out.maxComments = Number(n.maxComments);
  if (n.suggestionBlocks !== undefined) out.suggestionBlocks = String(n.suggestionBlocks) === "true";
  return out;
}

export interface ImportResult {
  settings: Portable;
  sections: number;
  rules: number;
}

/** Replaces the settings and review rules with the contents of an exported file. Throws a readable error for anything else. */
export async function importXml(xml: string): Promise<ImportResult> {
  if (xml.length > 2_000_000) throw new Error("The file is too large to be a settings export.");
  if (typeof xml !== "string" || !xml.trim()) throw new Error("The file is empty");
  const parser = new XMLParser({ ignoreAttributes: false, parseTagValue: false, parseAttributeValue: false, processEntities: true, trimValues: true });
  let doc: any;
  try {
    doc = parser.parse(xml)[ROOT];
  } catch {
    throw new Error("The file is not valid XML");
  }
  if (!doc) throw new Error(`Not a Multiverse export: missing <${ROOT}> element`);
  if (Number(doc["@_version"]) > VERSION) throw new Error("This file was exported by a newer version of the app");

  const s = doc.settings ?? {};
  const parsedProfiles = asArray(doc.profiles?.profile).map((p: any) => ({
    profile: {
      id: String(p["@_id"] ?? ""),
      name: String(p["@_name"] ?? ""),
      patterns: asArray(p.patterns?.pattern).map(text),
      style: parseStyle(p.style),
      instructions: parseInstructions(p.instructions),
      customRules: p["@_customRules"] === "true" && !!p.rules,
    },
    sections: p.rules ? parseSections(p.rules) : undefined,
  }));
  const current = await loadSettings();
  const num = (v: unknown) => (v === undefined ? undefined : Number(v));
  const settings = sanitize({
    ...current,
    ignoredRepos: asArray(s.ignoredRepos?.repo).map(text),
    ignoredAuthors: asArray(s.ignoredAuthors?.author).map(text),
    ticketRegex: s.ticketRegex === undefined ? current.ticketRegex : text(s.ticketRegex),
    ticketRegexByRepo: s.ticketRegexByRepo === undefined ? current.ticketRegexByRepo :
      Object.fromEntries(asArray(s.ticketRegexByRepo.override).map((entry: any) => [String(entry["@_repo"] ?? ""), text(entry)])),
    autoRefresh: s.autoRefresh === undefined ? true : String(s.autoRefresh) !== "false",
    pollSeconds: num(s.pollSeconds),
    parallelReviews: num(s.parallelReviews),
    model: s.model === undefined ? undefined : text(s.model),
    strictness: s.strictness,
    maxComments: num(s.maxComments) ?? 0,
    tone: s.tone,
    length: s.length,
    language: s.language === undefined ? undefined : text(s.language),
    suggestionBlocks: s.suggestionBlocks === undefined ? true : s.suggestionBlocks === "true",
    instructions: parseInstructions(s.instructions),
    allowPosting: current.allowPosting,
    host: current.host,
    extraHosts: current.extraHosts,
    sources: doc.sources ? parseSources(doc.sources) : current.sources,
    profiles: doc.profiles ? parsedProfiles.map((x) => x.profile) : current.profiles,
  });

  const sections = parseSections(doc.rules);

  await saveSettings(settings);
  if (doc.rules) await writeRuleSections(sections);
  const saved = await loadSettings();
  for (const x of parsedProfiles) {
    const kept = saved.profiles.find((p) => p.name === x.profile.name && p.patterns.join() === x.profile.patterns.join());
    if (kept?.customRules && x.sections) await writeRuleSections(x.sections, kept.id);
  }
  const { allowPosting: _a, host: _h, extraHosts: _e, ...portable } = settings;
  return { settings: portable, sections: sections.length, rules: sections.reduce((n, sec) => n + sec.items.length, 0) };
}
