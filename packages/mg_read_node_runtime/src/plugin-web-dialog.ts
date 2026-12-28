/** A user-initiated, bounded HTML sheet with a one-shot, same-origin result.
 * No page scripts are run against an external site or the source's browser profile.
 */
import { randomBytes } from "node:crypto";
import { createServer } from "node:http";
import { once } from "node:events";
import type { PluginDialogApi, PluginJsonObject } from "@mgread/source-api";
import { browserSessionErrorCode, type PluginBrowserSessionProvider } from "./plugin-browser-session.js";
import { background } from "./browser-work.js";
import type { PluginPackageDescriptor } from "./plugin-package.js";
import { PluginManagerError, type PluginInvocationScope } from "./plugin-manager-contract.js";
import { createPluginWebViewApi } from "./plugin-webview-page.js";

const active = new Set<string>();
const maxBytes = 32 * 1024;
const bridge = `<script>(() => {
  let sent = false;
  function finish(state, value) {
    if (sent) return;
    const body = JSON.stringify({state, value});
    sent = true;
    fetch(location.pathname, {method:"POST", headers:{"Content-Type":"application/json"},
      credentials:"omit", cache:"no-store", keepalive:true, body}).catch(() => {});
  }
  Object.defineProperty(window,"mgreadDialog",{value:Object.freeze({
    complete(value){finish("done",value)}, cancel(){finish("cancel")}, fail(){finish("error")}
  })});
  addEventListener("pagehide", () => finish("cancel"), {once:true});
})();</script>`;

export async function openWebDialog(
  options: Parameters<PluginDialogApi["openWebView"]>[0],
  source: Pick<PluginPackageDescriptor, "id" | "displayName">,
  provider: PluginBrowserSessionProvider,
  scope: PluginInvocationScope,
  platform = process.platform,
): Promise<PluginJsonObject | null> {
  const { html, title, timeoutMs = 120_000 } = options;
  if (typeof html !== "string" || !html.trim() || Buffer.byteLength(html) > 256 * 1024 ||
      typeof title !== "string" || !title.trim() || title.length > 100 ||
      !Number.isSafeInteger(timeoutMs) || timeoutMs < 1 || timeoutMs > 180_000 || active.has(source.id)) {
    throw new PluginManagerError("invalid_request");
  }
  if (background(scope)) throw new PluginManagerError("interaction_required");
  // Android's ephemeral window has its own process. It is never a website
  // account, including on WebViews without multi-profile support.
  const android = platform === "android";
  const pluginId = (android ? "mgdialog_" : "mgaccount_") + randomBytes(16).toString("hex");
  const pluginName = (source.displayName + " · " + title).slice(0, 128);
  const path = "/" + randomBytes(24).toString("hex");
  const document = html.replace(/^(\s*<!doctype html>)?/iu, "$1" + bridge);
  const budget = Math.min(timeoutMs, Number(scope.deadlineUnixMs) - Date.now());
  if (budget <= 0) throw new PluginManagerError("timeout");
  const signal = AbortSignal.any([scope.signal, AbortSignal.timeout(budget)]);
  const windowLifetime = new AbortController();
  signal.throwIfAborted();
  const { promise, resolve } = Promise.withResolvers<PluginJsonObject | null | "failed" | "timeout">();
  const abort = () => resolve("timeout");
  let host = "";
  let served = false;
  const server = createServer({ requestTimeout: 5000, headersTimeout: 5000 }, async (req, res) => {
    res.setHeader("Cache-Control", "no-store");
    res.setHeader("Referrer-Policy", "no-referrer");
    res.setHeader("Content-Security-Policy", "frame-ancestors 'none'; object-src 'none'; base-uri 'none'; form-action 'none'");
    if (!host || req.headers.host !== host || req.url !== path) return res.writeHead(404).end();
    if (req.method === "GET" && !served) {
      served = true;
      return res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" }).end(document);
    }
    if (!served || req.method !== "POST" || req.headers.origin !== "http://" + host ||
        req.headers["content-type"] !== "application/json") return res.writeHead(403).end();
    try {
      const chunks: Buffer[] = [];
      let size = 0;
      for await (const chunk of req) {
        size += chunk.length;
        if (size > maxBytes) throw new Error();
        chunks.push(chunk);
      }
      const { state, value } = JSON.parse(Buffer.concat(chunks).toString("utf8"));
      const result = state === "cancel" ? null : state === "done" && value && typeof value === "object" &&
        !Array.isArray(value) ? value as PluginJsonObject : "failed";
      res.writeHead(204).end();
      resolve(result);
    } catch {
      res.writeHead(400).end();
      resolve("failed");
    }
  });
  active.add(source.id);
  signal.addEventListener("abort", abort, { once: true });
  try {
    server.listen(0, "127.0.0.1");
    await once(server, "listening", { signal });
    const address = server.address();
    if (!address || typeof address === "string") throw new PluginManagerError("unsupported");
    host = "127.0.0.1:" + address.port;
    const url = "http://" + host + path;
    if (android) {
      // The native request lives until dismissal. Only the one-shot HTTP
      // callback carries the result. Cancellation closes the exact window.
      void provider.request({operation: "page.open", pluginId, pluginName, visible: true, dialogUrl: url,
        signal: AbortSignal.any([signal, windowLifetime.signal]), timeoutMs: budget, version: 1,
      }).then(value => {
        const code = browserSessionErrorCode(value);
        if (code === "timeout") resolve("timeout");
        else if (!code && (value as {dismissed?: boolean})?.dismissed === true) resolve(null);
        else resolve("failed");
      }, () => resolve("failed"));
    } else {
      const web = createPluginWebViewApi({
        pluginId, pluginName,
        // The page queue is weakly bound to this request, never a growing per-profile map.
        provider: { request: request => provider.request(request) },
        withScope: operation => operation({ ...scope, signal }),
      });
      await web.withPage({ visible: true, timeoutMs: Math.min(budget, 45000) }, async page => {
        await page.navigate(url);
        await page.show();
      });
    }
    const result = await promise;
    if (result === "timeout") throw new PluginManagerError("timeout");
    if (result === "failed") throw new PluginManagerError("plugin_execution_failed");
    return result;
  } finally {
    signal.removeEventListener("abort", abort);
    windowLifetime.abort();
    server.close();
    server.closeAllConnections();
    try {
      if (!android) await provider.request({ operation: "page.close", pluginId, pluginName, clearAccount: true,
        signal: AbortSignal.timeout(5000), timeoutMs: 5000, version: 1 });
    } catch { /* The window may already have been closed by the user. */ }
    finally { active.delete(source.id); }
  }
}
