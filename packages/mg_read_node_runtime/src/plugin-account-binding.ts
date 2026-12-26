/** Host-private permission records. No profile names, grants or website data enter source APIs. */
import { createHash, randomUUID } from "node:crypto";
import { readFile, readdir, rm } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import type { PluginWebsiteAccount } from "@mgread/source-api";
import { atomicWrite, isMissingPath } from "./plugin-manager-files.js";
import { readPluginProject, resolveInside, type PluginPackageDescriptor } from "./plugin-package.js";

const digest = (value: unknown) => createHash("sha256").update(JSON.stringify(value)).digest("hex");

// The parser already enforces HTTPS, a single origin and fixed GETs. Source-local
// read names and ordering confer no authority. A removed permission is dropped.
function readGrants(account: PluginWebsiteAccount): string[] {
  return [...new Set(account.reads.map(read => digest([read.method, read.url])))].sort();
}

async function matchesLegacyKey(descriptor: PluginPackageDescriptor, key: string): Promise<boolean> {
  const { id, version, account, projectRoot, entry } = descriptor;
  const bytes = await readFile(resolveInside(projectRoot, entry));
  return createHash("sha256").update(JSON.stringify([id, version, account])).update(bytes).digest("hex") === key;
}

// A v1 record contains no readable permissions. Prove which exact package was
// authorized before carrying a session forward. Never import old source code.
async function canMigrate(descriptor: PluginPackageDescriptor, account: PluginWebsiteAccount,
                          key: string, versions: string, reads: string[]): Promise<boolean> {
  if (await matchesLegacyKey(descriptor, key)) return true;
  if (dirname(descriptor.projectRoot) !== versions) return false;
  for (const dir of await readdir(versions, { withFileTypes: true })) {
    if (!dir.isDirectory() || dir.name === descriptor.version || dir.name.startsWith(".")) continue;
    try {
      const { descriptor: prior } = await readPluginProject(resolve(versions, dir.name));
      const old = prior.account;
      if (prior.id !== descriptor.id || prior.version !== dir.name || !old || "mode" in old ||
          old.version !== account.version || old.loginUrl !== account.loginUrl) continue;
      const granted = readGrants(old);
      if (reads.every(read => granted.includes(read)) && await matchesLegacyKey(prior, key)) return true;
    } catch {
      // A damaged or unavailable package cannot establish a prior grant.
    }
  }
  return false;
}

/** Called under the host's per-source account queue. Logout revokes before the browser closes. */
export async function accountProfile(dataRoot: string, descriptor: PluginPackageDescriptor,
                                     account: PluginWebsiteAccount, action: unknown, check: () => void): Promise<string | null> {
  const { id } = descriptor;
  const file = resolve(dataRoot, "plugin-accounts", id);
  const saved = await readFile(file, "utf8").catch(error => {
    if (!isMissingPath(error)) throw error;
    return "";
  });
  if (!saved && action !== "login") return null;
  const versions = resolve(dataRoot, "plugins", id, "versions");
  const installation = dirname(descriptor.projectRoot) === versions ? "installed" : "development";
  const owner = digest([installation, id, account.version, account.loginUrl]);
  const reads = readGrants(account);
  let uuid: string | undefined;
  const legacy = /^([a-f0-9]{64})\/([a-f0-9]{32})$/.exec(saved);
  if (legacy) {
    if (await canMigrate(descriptor, account, legacy[1]!, versions, reads)) uuid = legacy[2];
  } else if (/^v2\/[a-f0-9]{64}\/[a-f0-9]{32}(?:\/[a-f0-9]{64}){1,16}$/.test(saved)) {
    const [, key, profile, ...granted] = saved.split("/");
    if (key === owner && reads.every(read => granted.includes(read))) uuid = profile;
  }
  if (!uuid && action === "login") uuid = randomUUID().replaceAll("-", "");
  if (!uuid) return null;
  check();
  const next = ["v2", owner, uuid, ...reads].join("/");
  if (action === "logout") await rm(file, { force: true });
  else if (saved !== next) await atomicWrite(file, next);
  return "mgaccount_" + uuid;
}
