export interface DiffLines {
  RIGHT: Set<number>;
  LEFT: Set<number>;
}

export type DiffIndex = Map<string, DiffLines>;

/** Index which lines of each file can carry an inline comment (lines present in the diff hunks). */
export function indexDiff(diff: string): DiffIndex {
  const index: DiffIndex = new Map();
  let current: DiffLines | null = null;
  let left = 0;
  let right = 0;
  let inHunk = false;
  const lines = diff.split("\n");
  // The newline ending the diff is not a context line.
  if (lines.at(-1) === "") lines.pop();
  for (const line of lines) {
    if (line.startsWith("diff --git ")) {
      current = null;
      inHunk = false;
      continue;
    }
    if (!inHunk && line.startsWith("+++ ")) {
      const p = line.slice(4).trim();
      if (p !== "/dev/null") {
        current = { RIGHT: new Set(), LEFT: new Set() };
        index.set(p.replace(/^b\//, ""), current);
      }
      continue;
    }
    if (!inHunk && line.startsWith("--- ")) continue;
    const hunk = /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/.exec(line);
    if (hunk) {
      left = Number(hunk[1]);
      right = Number(hunk[2]);
      inHunk = true;
      continue;
    }
    if (!inHunk || !current) continue;
    if (line.startsWith("+")) current.RIGHT.add(right++);
    else if (line.startsWith("-")) current.LEFT.add(left++);
    else if (line.startsWith("\\")) continue;
    else {
      current.RIGHT.add(right++);
      current.LEFT.add(left++);
    }
  }
  return index;
}

export function isLineInDiff(index: DiffIndex, path: string, line: number, side: "LEFT" | "RIGHT" = "RIGHT"): boolean {
  return index.get(path)?.[side].has(line) ?? false;
}

/** The part of a unified diff that belongs to one file (empty when the file is not in the diff). */
export function fileDiff(diff: string, path: string): string {
  const parts = diff.split(/^(?=diff --git )/m);
  return parts.find((p) => p.startsWith("diff --git ") && new RegExp(`^\\+\\+\\+ b/${path.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}$`, "m").test(p))
    ?? parts.find((p) => p.includes(` b/${path}\n`)) ?? "";
}
