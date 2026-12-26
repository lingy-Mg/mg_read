/** Host-owned website sessions. A profile id containing "_" is outside the
 * plugin-id grammar. Never expose it through a plugin argument or log payload. */
import { createHash, randomUUID } from "node:crypto";
import { mkdir, readFile, rm, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import { browserSessionErrorCode, requestPluginBrowserSession, type PluginBrowserSessionProvider } from "./plugin-browser-session.js";
import { createPluginWebViewApi } from "./plugin-webview-page.js";
import { PluginManagerError, type LoadedPlugin, type PluginInvocationScope } from "./plugin-manager-contract.js";
import type { JsonObject } from "./protocol.js";
import type { AsyncLocalStorage } from "node:async_hooks";
import type { PluginAccountEntry, PluginAccountSession } from "@mgread/source-api";

type State = "signedOut" | "signedIn" | "unknown";
function state(status: State, components: readonly JsonObject[] = [], entries?: readonly PluginAccountEntry[]) {
  // Project into the existing validated document. Empty and omitted have
  // different meanings for sources which predate independent profile links.
  if (status === "signedIn" && entries !== undefined) {
    const invalid = () => { throw new PluginManagerError("plugin_invalid_response"); };
    if (!Array.isArray(entries) || components.some(c => c.type === "categoryCollection")) invalid();
    const seen = new Set<string>();
    const categories = entries.map(entry => {
      if (!entry || typeof entry.id !== "string" || !/^[a-z0-9_-]{1,48}$/.test(entry.id) ||
          typeof entry.target !== "string" || !entry.target.trim() || entry.target.length > 128 || seen.has(entry.target) ||
          typeof entry.label !== "string" || !entry.label.trim() ||
          (entry.icon !== undefined && !["books","star","history","audio","book","video"].includes(entry.icon))) invalid();
      seen.add(entry.target);
      return { id: entry.id, title: entry.label, target: entry.target, icon: entry.icon ?? null, count: entry.count ?? null, url: null };
    });
    components = [...components, { type: "categoryCollection", id: "account-entries", layout: "chips", categories }];
  }
  return { kind: "document", document: { components }, accountStatus: status };
}

export class PluginAccountHost {
  readonly #root: string;
  readonly #browser: PluginBrowserSessionProvider | undefined;
  readonly #pending = new Map<string, Promise<unknown>>();
  readonly #fingerprints = new WeakMap<LoadedPlugin, string>();

  constructor(root: string, browser: PluginBrowserSessionProvider | undefined) {
    this.#root = resolve(root, "plugin-accounts");
    this.#browser = browser;
  }

  // Serialize only account actions. No invocation remains open waiting for a person.
  async run(plugin: LoadedPlugin, request: JsonObject, scope: PluginInvocationScope,
            storage: AsyncLocalStorage<PluginInvocationScope>): Promise<unknown> {
    const key = plugin.descriptor.id;
    const job = (this.#pending.get(key) ?? Promise.resolve()).catch(() => {}).then(() =>
      this.#execute(plugin, request, scope, storage));
    this.#pending.set(key, job);
    try { return await job; } finally { if (this.#pending.get(key) === job) this.#pending.delete(key); }
  }

  async #execute(plugin: LoadedPlugin, request: JsonObject, scope: PluginInvocationScope,
                 storage: AsyncLocalStorage<PluginInvocationScope>): Promise<unknown> {
    const { id, account, version } = plugin.descriptor;
    const api = plugin.module.account;
    const provider = this.#browser;
    if (!account || !api) throw new PluginManagerError("unsupported");
    const check = () => {
      if (scope.signal.aborted || Date.now() >= Number(scope.deadlineUnixMs)) throw new PluginManagerError("cancelled");
    };
    check();
    const action = request.accountAction;
    if ("mode" in account) {
      // A form is opened by the user in Flutter. Background account checks cannot
      // start a browser interaction or gain access to the website's cookie jar.
      if (action !== "state" && action !== "page") throw new PluginManagerError("unsupported");
      return storage.run(scope, async () => {
        const result = await api.getState();
        check();
        if (!["signedIn", "signedOut", "unknown"].includes(result.status) || !Array.isArray(result.components) ||
            result.components.some(c => !["profileCard","categoryCollection","formDialog"].includes(c?.type as string)) ||
            result.components.filter(c => c.type === "formDialog").length !== 1) {
          throw new PluginManagerError("plugin_invalid_response");
        }
        if (action === "state") return state(result.status, result.components, result.entries);
        if (result.status !== "signedIn") throw new PluginManagerError("interaction_required");
        return api.getPage({ target: request.target as string | null, cursor: request.cursor as string | null,
          collectionId: request.collectionId as string | null, pageSize: request.pageSize as number });
      });
    }
    if (!provider) throw new PluginManagerError("unsupported");
    const file = resolve(this.#root, id);
    // Bind consent to the loaded code as well as the endpoint declarations.
    let fingerprint = this.#fingerprints.get(plugin);
    if (!fingerprint) {
      const entry = await readFile(resolve(plugin.descriptor.projectRoot, plugin.descriptor.entry));
      fingerprint = createHash("sha256").update(JSON.stringify([id, version, account])).update(entry).digest("hex");
      this.#fingerprints.set(plugin, fingerprint);
    }
    const saved = await readFile(file, "utf8").catch((error: NodeJS.ErrnoException) => {
      if (error.code !== "ENOENT") throw error;
      return "";
    });
    const [key, uuid] = saved.split("/");
    let profile = key === fingerprint && uuid && /^[a-f0-9]{32}$/.test(uuid) ? "mgaccount_" + uuid : null;
    if (!profile && action === "login") {
      await mkdir(this.#root, { recursive: true });
      check();
      const next = randomUUID().replaceAll("-", "");
      await writeFile(file, fingerprint + "/" + next, { mode: 0o600 });
      profile = "mgaccount_" + next;
    }
    check();
    if (!profile) {
      if (action === "page") throw new PluginManagerError("interaction_required");
      return state("signedOut");
    }
    const pluginId = profile;
    const pluginName = new URL(account.loginUrl).host;
    const close = async (clearAccount = false) => {
      const result = await provider.request({ operation: clearAccount ? "page.close" : "page.hide", pluginId, pluginName,
        ...(clearAccount ? { clearAccount: true } : {}),
        signal: AbortSignal.timeout(5000), timeoutMs: 5000, version: 1 });
      if (!clearAccount && browserSessionErrorCode(result) === "unsupported") return;
      if (browserSessionErrorCode(result)) throw new PluginManagerError("plugin_execution_failed");
    };
    if (action === "logout" || action === "close") {
      // Closing after a login keeps the browser profile. Logout revokes the binding
      // before releasing the window, so a late cookie write cannot revive it.
      if (action === "logout") await rm(file, { force: true });
      await close(action === "logout");
      return state(action === "logout" ? "signedOut" : "unknown");
    }
    if (action === "login") {
      const web = createPluginWebViewApi({ pluginId, pluginName, provider, withScope: operation => operation(scope) });
      try {
        await web.withPage({ visible: true, timeoutMs: 45000 }, async page => {
          await page.navigate(account.loginUrl, { timeoutMs: 40000 });
          await page.show();
        });
        check();
        return state("unknown");
      } catch (error) {
        await close().catch(() => {});
        throw error;
      }
    }
    let active = true;
    const session: PluginAccountSession = Object.freeze({
      async fetch({ id: readId }: { id: string }) {
        check();
        const read = account.reads.find(item => item.id === readId);
        if (!active || !read) throw new PluginManagerError("invalid_request");
        const response = await requestPluginBrowserSession(provider, pluginId, {
          version: 1, sessionKey: "account", presentation: "hidden", interaction: "silent", transport: "http",
          method: "GET", headers: { accept: "application/json, text/plain, */*" }, url: read.url, body: null,
          timeoutMs: 15000, maxResponseBytes: 2 * 1024 * 1024,
        }, scope.signal, scope.deadlineUnixMs);
        check();
        if (!active || new URL(response.finalUrl).origin !== new URL(read.url).origin) throw new PluginManagerError("invalid_request");
        return Object.freeze({ status: response.status, body: response.body });
      },
    });
    try {
      return await storage.run({ ...scope, account: { owner: id, session } }, async () => {
        if (action === "state") {
          const result = await api.getState();
          if (result.status === "signedOut" || result.status === "unknown") return state(result.status);
          if (result.status !== "signedIn" || !Array.isArray(result.components)) throw new PluginManagerError("plugin_invalid_response");
          return state(result.status, result.components, result.entries);
        }
        return api.getPage({ target: request.target as string | null, cursor: request.cursor as string | null,
          collectionId: request.collectionId as string | null, pageSize: request.pageSize as number });
      });
    } finally { active = false; }
  }
}
