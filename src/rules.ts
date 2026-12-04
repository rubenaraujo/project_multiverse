import { mkdir, readFile, rm, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { config } from "./config.js";
import { logWarn } from "./log.js";

// Only these skill files are editable from the app.
export const RULE_FILES = {
  "review-rules": "references/review-rules.md",
  "comment-style": "references/comment-style.md",
  "draft-format": "references/draft-format.md",
  "re-review": "references/re-review.md",
  skill: "SKILL.md",
} as const;

export type RuleName = keyof typeof RULE_FILES;

export const isRuleName = (n: string): n is RuleName => n in RULE_FILES;

export const readRule = (name: RuleName) => readFile(join(config.skillDir, RULE_FILES[name]), "utf8");

export async function writeRule(name: RuleName, content: string) {
  if (!content.trim()) throw new Error("Rule file cannot be empty");
  await writeFile(join(config.skillDir, RULE_FILES[name]), content, "utf8");
}

export interface RuleItem {
  text: string;
  enabled: boolean;
}

export interface RuleSection {
  kind: "focus" | "skip";
  title: string;
  /** Free text kept above the bullets (used by the skip list). */
  note: string;
  items: RuleItem[];
}

const PREAMBLE = `# Review Rules

The rules \`SKILL.md\` applies when reviewing a PR. Managed from the app's Settings: a bullet starting with \`[ ]\` is switched off and ignored in reviews. To add a rule by hand, append a bullet under the matching section (or create a new \`###\` section under Priority Areas).
`;

const OFF = /^\[ \]\s*/;

/** Parses review-rules.md into editable sections. Unknown prose outside the known layout is not kept. */
export function parseRules(md: string): RuleSection[] {
  const sections: RuleSection[] = [];
  let kind: RuleSection["kind"] | null = null;
  let cur: RuleSection | null = null;
  for (const raw of md.split("\n")) {
    const line = raw.trimEnd();
    const h2 = /^## (.+)/.exec(line);
    const h3 = /^### (.+)/.exec(line);
    if (h2) {
      kind = /skip/i.test(h2[1]) ? "skip" : /priority/i.test(h2[1]) ? "focus" : null;
      cur = null;
      if (kind === "skip") sections.push((cur = { kind, title: h2[1].trim(), note: "", items: [] }));
    } else if (h3 && kind === "focus") {
      sections.push((cur = { kind, title: h3[1].trim(), note: "", items: [] }));
    } else if (cur && /^- /.test(line)) {
      const body = line.slice(2);
      cur.items.push({ text: body.replace(OFF, "").trim(), enabled: !OFF.test(body) });
    } else if (cur && cur.kind === "skip" && line.trim() && !cur.items.length) {
      cur.note += (cur.note ? " " : "") + line.trim();
    }
  }
  return sections;
}

export function serializeRules(sections: RuleSection[]): string {
  const bullets = (s: RuleSection) =>
    s.items.filter((i) => i.text.trim()).map((i) => `- ${i.enabled ? "" : "[ ] "}${i.text.trim()}`).join("\n");
  const focus = sections.filter((s) => s.kind === "focus" && s.title.trim());
  const skip = sections.find((s) => s.kind === "skip");
  let out = `${PREAMBLE}\n## Priority Areas\n`;
  for (const s of focus) out += `\n### ${s.title.trim()}\n${bullets(s)}\n`;
  if (skip) out += `\n## ${skip.title.trim() || "Skip These (Low Value)"}\n\n${skip.note ? `${skip.note}\n` : ""}${bullets(skip)}\n`;
  return out;
}

/** Removes switched-off bullets so they never reach the model. */
export const stripDisabled = (md: string) =>
  md.split("\n").filter((l) => !/^- \[ \]/.test(l)).join("\n");

const PROFILE_ID = /^[\w-]{1,64}$/;
const profileFile = (id: string) => {
  if (!PROFILE_ID.test(id)) throw new Error("Invalid profile id");
  return join(config.dataDir, "profiles", `${id}.rules.md`);
};

/** Rules of a profile, or the global rules when profileId is empty or the profile has none of its own yet. */
export async function readRulesMarkdown(profileId?: string): Promise<string> {
  if (profileId) {
    try {
      return await readFile(profileFile(profileId), "utf8");
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code !== "ENOENT") logWarn("rules.profile_read_failed", e, { profileId });
      // fall back to the global rules
    }
  }
  return readRule("review-rules");
}

export const readRuleSections = async (profileId?: string) => parseRules(await readRulesMarkdown(profileId));

export async function writeRuleSections(sections: RuleSection[], profileId?: string) {
  if (!profileId) return writeRule("review-rules", serializeRules(sections));
  await mkdir(join(config.dataDir, "profiles"), { recursive: true });
  await writeFile(profileFile(profileId), serializeRules(sections), "utf8");
}

export const deleteProfileRules = (id: string) => rm(profileFile(id), { force: true });
