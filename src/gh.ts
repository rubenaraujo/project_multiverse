import { execFile } from "node:child_process";
import { AsyncLocalStorage } from "node:async_hooks";
import { config } from "./config.js";

const hostScope = new AsyncLocalStorage<string>();

/** Runs fn with every gh call inside it (even deep in async code) targeting this host; a no-op without a host. */
export const withHost = <T>(host: string | undefined, fn: () => T): T => (host ? hostScope.run(host, fn) : fn());

/** The host gh calls target right now. */
export const hostNow = () => hostScope.getStore() ?? config.host;

export function run(cmd: string, args: string[], opts: { input?: string; host?: string } = {}): Promise<string> {
  return new Promise((resolve, reject) => {
    const child = execFile(
      cmd,
      args,
      { maxBuffer: 64 * 1024 * 1024, env: { ...process.env, GH_HOST: opts.host ?? hostNow() } },
      (err, stdout, stderr) => {
        if (err) reject(new Error(`${cmd} ${args.slice(0, 3).join(" ")} failed: ${stderr || err.message}`));
        else resolve(stdout);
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
