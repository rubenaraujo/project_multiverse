import { execFile } from "node:child_process";
import { config } from "./config.js";
import type { Settings } from "./settings.js";

export interface GhHost {
  host: string;
  login: string;
  active: boolean;
}

/** Hosts the gh CLI is signed in to. Runs without GH_HOST so every host is reported. */
export function listHosts(): Promise<GhHost[]> {
  const env = { ...process.env };
  delete env.GH_HOST;
  return new Promise((resolve) => {
    execFile("gh", ["auth", "status", "--json", "hosts"], { env }, (_err, stdout) => {
      try {
        const hosts = JSON.parse(stdout).hosts as Record<string, any[]>;
        resolve(
          Object.values(hosts).flat()
            .filter((h) => h.state === "success")
            .map((h) => ({ host: h.host, login: h.login, active: !!h.active })),
        );
      } catch {
        resolve([]);
      }
    });
  });
}

/** The host to use: the setting, else GH_HOST, else the first signed-in host, else github.com. */
export async function resolveHost(s: Pick<Settings, "host">): Promise<string> {
  if (s.host) return s.host;
  if (process.env.GH_HOST) return process.env.GH_HOST;
  return (await listHosts())[0]?.host ?? "github.com";
}

/** Points all gh calls at the configured host. Returns true when the host changed. */
export async function applyHost(s: Pick<Settings, "host">): Promise<boolean> {
  const next = await resolveHost(s);
  if (next === config.host) return false;
  config.host = next;
  return true;
}
