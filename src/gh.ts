import { execFile } from "node:child_process";
import { AsyncLocalStorage } from "node:async_hooks";
import { config } from "./config.js";
import { logError, redactSensitive } from "./log.js";

const hostScope = new AsyncLocalStorage<string>();

/** Runs fn with every gh call inside it (even deep in async code) targeting this host; a no-op without a host. */
export const withHost = <T>(host: string | undefined, fn: () => T): T => (host ? hostScope.run(host, fn) : fn());

/** The host gh calls target right now. */
export const hostNow = () => hostScope.getStore() ?? config.host;

function summarizeApiResponse(stdout: string): string | undefined {
  const separator = stdout.indexOf("\r\n\r\n") >= 0 ? stdout.indexOf("\r\n\r\n") + 4 : stdout.indexOf("\n\n") + 2;
  if (separator < 2) return undefined;
  const headers = stdout.slice(0, separator);
  const body = stdout.slice(separator).trim();
  let response: { message?: unknown; errors?: unknown } | undefined;
  try { response = JSON.parse(body); } catch { return undefined; }
  if (!response || typeof response.message !== "string") return undefined;
  const short = (value: string, limit = 300) => value.replace(/\s+/g, " ").slice(0, limit);
  const status = headers.match(/^HTTP\/\S+\s+(\d{3})/im)?.[1];
  const requestId = headers.match(/^x-github-request-id:\s*([^\s]+)/im)?.[1]?.slice(0, 100);
  const errors = Array.isArray(response.errors)
    ? response.errors.slice(0, 5).map((value) => {
      if (!value || typeof value !== "object") return short(String(value));
      const item = value as Record<string, unknown>;
      return [item.field, item.code, item.message].filter((part) => typeof part === "string").map((part) => short(part)).join(": ");
    }).filter(Boolean)
    : [];
  return redactSensitive([
    status ? `GitHub HTTP ${status}` : "GitHub API",
    short(response.message),
    ...errors,
    requestId ? `request ID ${requestId}` : undefined,
  ].filter(Boolean).join("; "));
}

export function run(cmd: string, args: string[], opts: { input?: string; host?: string } = {}): Promise<string> {
  return new Promise((resolve, reject) => {
    const child = execFile(
      cmd,
      args,
      { maxBuffer: 64 * 1024 * 1024, env: { ...process.env, GH_HOST: opts.host ?? hostNow() } },
      (err, stdout, stderr) => {
        if (!err) {
          resolve(stdout);
          return;
        }
        const command = `${cmd} ${args.slice(0, 3).join(" ")}`;
        const exitCode = typeof err.code === "number" ? err.code : undefined;
        const details = [redactSensitive(stderr.trim()), args.includes("--include") ? summarizeApiResponse(stdout) : undefined].filter(Boolean).join("; ");
        const failure = new Error(redactSensitive(`${command} failed${exitCode === undefined ? "" : ` (exit ${exitCode})`}: ${details || err.message}`));
        logError("gh.command_failed", failure, {
          command: `${cmd} ${args[0] ?? ""}`.trim(),
          host: opts.host ?? hostNow(),
          exitCode,
          signal: err.signal ?? undefined,
        });
        reject(failure);
      },
    );
    if (opts.input !== undefined) child.stdin?.end(opts.input);
  });
}

export const gh = (args: string[], opts?: { input?: string; host?: string }) => run("gh", args, opts);

export async function ghJson<T>(args: string[], opts?: { input?: string; host?: string }): Promise<T> {
  return JSON.parse(await gh(args, opts)) as T;
}

export async function graphql<T>(query: string, vars: Record<string, string | number>): Promise<T> {
  const args = ["api", "graphql", "-f", `query=${query}`];
  for (const [k, v] of Object.entries(vars)) args.push(typeof v === "number" ? "-F" : "-f", `${k}=${v}`);
  return ghJson<T>(args);
}
