/**
 * Plugin-facing single-page WebView capability.
 *
 * One plugin owns at most one host page. The Runtime validates operation shape
 * and JSON transport safety, serializes ordinary page work, and lets lifecycle
 * controls bypass that queue. It never filters script source or JSON fields.
 * Cookies, WebView handles and platform objects stay inside the host.
 */
import { Buffer } from "node:buffer";
import { randomUUID } from "node:crypto";
import { background, BrowserQueue, browserWork, currentLease, type BrowserLease, type BrowserScope } from "./browser-work.js";
import { contentLimits } from './content-limits.js';
import { PluginManagerError } from "./plugin-manager-contract.js";
import type {
  PluginJsonObject,
  PluginJsonValue,
  PluginWebViewApi,
  PluginWebViewCallOptions,
  PluginWebViewFetchRequest,
  PluginWebViewFetchResponse,
  PluginWebViewKey,
  PluginWebViewPage,
  PluginWebViewOpenOptions,
  PluginWebViewTaskOptions,
} from "@mgread/source-api";
import {
  browserSessionErrorCode,
  maximumBrowserResponseBytes,
  PluginBrowserSessionError,
  type PluginBrowserSessionProvider,
  type PluginWebViewHostRequest,
} from "./plugin-browser-session.js";

export type {
  PluginJsonObject,
  PluginJsonValue,
  PluginWebViewApi,
  PluginWebViewCallOptions,
  PluginWebViewFetchRequest,
  PluginWebViewFetchResponse,
  PluginWebViewKey,
  PluginWebViewPage,
} from "@mgread/source-api";

export const maximumWebViewTimeoutMs = 120_000;

type WebViewCallOptions = PluginWebViewCallOptions;

interface PageLease extends BrowserLease {
  readonly mode: "headless" | "source" | undefined;
  readonly binding: { input: "headless"; reservation: string } |
    { network: "source"; reservation: string } | undefined;
}

export function createPluginWebViewApi(options: {
  readonly log?: (level: "debug" | "error" | "info" | "warn", message: string) => void;
  readonly pluginId: string;
  readonly pluginName: string;
  readonly provider: PluginBrowserSessionProvider | undefined;
  readonly withScope: <T>(operation: (scope: {
    readonly deadlineUnixMs: string;
    readonly signal: AbortSignal;
  }) => Promise<T>) => Promise<T>;
}): PluginWebViewApi {
  const log = options.log ?? (() => {});
  const work = browserWork(options.provider, options.pluginId);
  // Both embedded Javet and the Android Node process use this platform.
  const android = process.platform === "android";
  type Page = PluginWebViewPage;
  type Action<T> = (page: Page) => T | PromiseLike<T>;
  let handle: { generation: number; page: Page } | undefined;

  return Object.freeze<PluginWebViewApi>({
    async open(callOptions) {
      work.checkIndependent();
      const task = callOptions as PluginWebViewTaskOptions | undefined;
      if (task?.input !== undefined || task?.network !== undefined) invalid();
      const visible = visibility(callOptions);
      const generation = await options.withScope(scope => work.queue.run(scope, timeout(callOptions?.timeoutMs),
        async (signal, deadline) => {
          await send(scope, "page.open", { visible }, signal, deadline);
          work.documents.set(scope.signal, work.document);
          return work.generation;
        }));
      if (generation !== work.generation) throw new PluginManagerError("cancelled");
      if (handle?.generation !== generation) handle = { generation, page: makePage(generation) };
      return handle.page;
    },
    async withPage<T>(first: PluginWebViewTaskOptions | Action<T>, second?: Action<T>): Promise<T> {
      work.checkIndependent();
      const callOptions = typeof first === "function" ? undefined : first;
      const action = typeof first === "function" ? first : second;
      if (typeof action !== "function") invalid();
      const visible = visibility(callOptions);
      const input = callOptions?.input;
      const network = callOptions?.network;
      if (input !== undefined && (input !== "headless" || visible)) invalid();
      if (network !== undefined && (network !== "source" || visible || input !== undefined)) invalid();
      return options.withScope(scope => work.queue.run(scope, timeout(callOptions?.timeoutMs), async (signal, deadline) => {
        const reservation = randomUUID();
        // Only Android selects a network. Desktop still enforces the read-only
        // callback contract without changing its ordinary hidden-page payload.
        const route = android && network ? { network, reservation } : undefined;
        const owner = route ?? { reservation };
        const lease: PageLease = {
          active: true, owner: work, queue: new BrowserQueue(), controls: new BrowserQueue(),
          scope: { signal, deadlineUnixMs: String(deadline) },
          mode: input ?? network,
          binding: input ? { input, reservation } : route,
        };
        const revoke = () => {
          if (!lease.active) return;
          lease.active = false;
          lease.queue.cancel();
          lease.controls.cancel();
          // An expired reservation is harmless. Never wait for an unresponsive
          // provider in the release path or let an old release unpin a new page.
          void send(scope, "page.release", owner, AbortSignal.timeout(1500), Date.now() + 1500)
            .catch(ignoreResult);
        };
        signal.addEventListener("abort", revoke, { once: true });
        try {
          const opened = await send(scope, "page.open", { visible, ...owner, ...(input ? { input } : {}) }, signal, deadline);
          signal.throwIfAborted();
          // Old hosts may ignore unknown options. Require explicit confirmation
          // before running an input or source-network callback on such a host.
          if (input && (!isRecord(opened) || opened.input !== input)) throw new PluginManagerError("unsupported");
          if (route && (!isRecord(opened) || opened.network !== route.network)) throw new PluginManagerError("unsupported");
          const page = makePage(work.generation, lease);
          // Assimilate custom thenables inside the lease as well. Otherwise
          // their then() could enqueue work behind the very callback awaiting it.
          return await currentLease.run(lease, async () => await action(page));
        } finally {
          signal.removeEventListener("abort", revoke);
          revoke();
        }
      }));
    },
  });

  function makePage(generation: number, lease?: PageLease): Page {
    function invoke(
      operation: PluginWebViewHostRequest["operation"],
      params: Readonly<Record<string, unknown>>,
      callOptions: WebViewCallOptions | undefined,
    ): Promise<unknown> {
      return options.withScope(async scope => {
        if (lease && (!lease.active || currentLease.getStore() !== lease)) throw new PluginManagerError("cancelled");
        if (lease && operation === "page.close") invalid();
        if (!lease) work.checkIndependent();
        const budget = timeout(callOptions?.timeoutMs);
        if (generation !== work.generation) {
          if (operation === "page.close") return {};
          throw new PluginManagerError("cancelled");
        }
        const control = operation === "page.show" || operation === "page.hide";
        if (control && lease?.mode) throw new PluginManagerError("interaction_required");
        if (lease?.mode === "source") {
          if (operation === "page.cdp") throw new PluginManagerError("unsupported");
          if (operation === "page.click" || operation === "page.input" || operation === "page.key") {
            throw new PluginManagerError("interaction_required");
          }
        }
        const closing = operation === "page.close";
        if (closing) {
          if (background(scope)) throw new PluginManagerError("interaction_required");
          if (scope.signal.aborted) throw new PluginManagerError("cancelled");
          if (Number(scope.deadlineUnixMs) <= Date.now()) throw new PluginManagerError("timeout");
          work.interrupt();
        }
        const queues = lease ?? work;
        const queue = control ? queues.controls : queues.queue;
        return queue.run(closing ? scope : lease?.scope ?? scope, budget, (signal, deadline) => {
          if (generation !== work.generation || lease?.active === false) throw new PluginManagerError("cancelled");
          if (closing) {
            return send(scope, operation, params, signal, deadline).then(result => {
              if (!signal.aborted) work.generation++;
              return result;
            });
          }
          if (operation === "page.navigate") work.moved(scope);
          else if (!lease) work.verify(scope);
          return send(scope, operation, lease?.binding ? { ...params, ...lease.binding } : params, signal, deadline);
        });
      });
    }

    const page: Page = {
      navigate: (url, callOptions) => invoke("page.navigate", { url: absoluteHttpUrl(url) }, callOptions).then(ignoreResult),
      async executeJavaScript<T extends PluginJsonValue = PluginJsonValue>(code: string, callOptions?: WebViewCallOptions): Promise<T> {
        const response = await invoke("page.evaluate", { code: nonEmptyString(code, 512 * 1024) }, callOptions);
        return readJsonValue(response, "value") as T;
      },
      async cdp<T extends PluginJsonValue = PluginJsonValue>(
        method: string,
        params?: PluginJsonObject,
        callOptions?: WebViewCallOptions,
      ): Promise<T> {
        const response = await invoke("page.cdp", {
          method: validateCdpMethod(method),
          params: validateCdpParams(params),
        }, callOptions);
        return readJsonValue(response, "value") as T;
      },
      getHtml: callOptions => invoke("page.html", {}, callOptions).then(response => readString(response, "html")),
      fetch: request => invoke("page.fetch", validateFetchRequest(request), request).then(readFetchResponse),
      click: request => invoke("page.click", validateCoordinates(request), request).then(ignoreResult),
      inputText: (text, callOptions) => invoke("page.input", { text: nonEmptyString(text, 64 * 1024) }, callOptions).then(ignoreResult),
      key: request => invoke("page.key", validateKeyRequest(request), request).then(ignoreResult),
      waitForText: request => invoke("page.waitText", validateWaitRequest(request), request)
        .then(response => Object.freeze({ url: readString(response, "url") })),
      waitForSelector: (selector, callOptions) => {
        const css = JSON.stringify(nonEmptyString(selector, 16 * 1024));
        return invoke("page.evaluate", { selector: css }, callOptions)
          .then(response => Object.freeze({ url: readString(response, "value") }));
      },
      getUrl: callOptions => invoke("page.getUrl", {}, callOptions).then(response => readString(response, "url")),
      show: callOptions => invoke("page.show", {}, callOptions).then(ignoreResult),
      hide: callOptions => invoke("page.hide", {}, callOptions).then(ignoreResult),
      close: callOptions => invoke("page.close", {}, callOptions).then(ignoreResult),
    };
    if (!lease) return Object.freeze(page);
    // Revoke also cancels commands the callback started without awaiting.
    // Observe those rejections while returning the original promise to callers.
    for (const [name, fn] of Object.entries(page)) {
      Object.defineProperty(page, name, { value: (...args: unknown[]) => {
        const result = Reflect.apply(fn, page, args) as Promise<unknown>;
        void result.catch(ignoreResult);
        return result;
      } });
    }
    return Object.freeze(page);
  }

  async function send(
    scope: BrowserScope,
    operation: PluginWebViewHostRequest["operation"],
    params: Readonly<Record<string, unknown>>,
    signal: AbortSignal,
    deadline: number,
  ): Promise<unknown> {
    if (!options.provider) throw new PluginManagerError("unsupported");
    const timeoutMs = Math.max(1, deadline - Date.now());
    const started = Date.now();
    // The browser must protect a user's foreground page even when a hidden
    // task was initiated by a high-priority reader action.
    const isBackground = params.input === "headless" || params.network === "source" || background(scope);
    if (isBackground && (params.visible === true || operation === "page.show")) {
      throw new PluginManagerError("interaction_required");
    }
    // A fixed, bounded DOM wait. Never interpolate selector text as script.
    const { selector, ...rest } = params;
    const payload = selector === undefined ? params : {
      ...rest,
      code: "const end=Date.now()+" + timeoutMs + ";while(!document.querySelector(" + selector +
        ")){if(Date.now()>=end)return null;await new Promise(r=>setTimeout(r,60))}return location.href;",
    };
    const request = Object.freeze({
      ...payload, operation, pluginId: options.pluginId, pluginName: options.pluginName,
      signal, timeoutMs, version: 1 as const, ...(isBackground ? { background: true } : {}),
    }) as PluginWebViewHostRequest;
    if (Buffer.byteLength(JSON.stringify(request)) > 1024 * 1024) invalid();
    log("debug", "WebView start " + operation);
    try {
      const response = await options.provider.request(request);
      const code = browserSessionErrorCode(response);
      if (code) throw new PluginManagerError(code);
      if (params.selector !== undefined && isRecord(response) && response.value === null) throw new PluginManagerError("timeout");
      log("debug", "WebView done " + operation + " ms=" + (Date.now() - started));
      return response;
    } catch (error) {
      log("error", "WebView failed " + operation + " code=" +
        (error instanceof PluginManagerError || isBrowserError(error) ? error.code : "plugin_execution_failed"));
      if (error instanceof PluginManagerError) throw error;
      if (isBrowserError(error)) throw new PluginManagerError(error.code);
      throw new PluginManagerError("plugin_execution_failed");
    }
  }
}

function visibility(options: PluginWebViewOpenOptions | undefined): boolean {
  const visible = options?.visible ?? false;
  if (typeof visible !== "boolean") invalid();
  return visible;
}

function timeout(value: unknown): number {
  if (value === undefined) return 30_000;
  if (!Number.isSafeInteger(value) || (value as number) < 1 || (value as number) > maximumWebViewTimeoutMs) invalid();
  return value as number;
}

function validateFetchRequest(value: unknown): Readonly<Record<string, unknown>> {
  if (!isRecord(value)) invalid();
  const method = value.method === undefined ? "GET" : nonEmptyString(value.method, 32).toUpperCase();
  if (!/^[A-Z]+$/u.test(method)) invalid();
  const responseType = value.responseType ?? "text";
  if (responseType !== "text" && responseType !== "json" && responseType !== "base64") invalid();
  if (value.body !== undefined && value.body !== null && typeof value.body !== "string") invalid();
  if (!isRecord(value.headers ?? {})) invalid();
  const headers: Record<string, string> = {};
  for (const [name, header] of Object.entries(value.headers ?? {})) {
    if (typeof header !== "string" || name.length === 0 || name.length > 256 || header.length > 64 * 1024) invalid();
    headers[name] = header;
  }
  return Object.freeze({
    body: value.body ?? null,
    headers: Object.freeze(headers),
    method,
    responseType,
    url: absoluteHttpUrl(value.url),
  });
}

function validateCoordinates(value: unknown): Readonly<Record<string, unknown>> {
  if (!isRecord(value) || !finiteCoordinate(value.x) || !finiteCoordinate(value.y)) invalid();
  return Object.freeze({ x: value.x, y: value.y });
}

function validateCdpMethod(value: unknown): string {
  return nonEmptyString(value, 256);
}

function validateCdpParams(value: unknown): PluginJsonObject {
  if (value === undefined) return Object.freeze({});
  if (!isRecord(value) || !isJsonValue(value) || new TextEncoder().encode(JSON.stringify(value)).byteLength > 512 * 1024) invalid();
  return Object.freeze(value as PluginJsonObject);
}

function validateKeyRequest(value: unknown): Readonly<Record<string, unknown>> {
  if (!isRecord(value) || !webViewKeys.has(value.key as PluginWebViewKey)) invalid();
  const modifiers = value.modifiers ?? [];
  if (!Array.isArray(modifiers) || new Set(modifiers).size !== modifiers.length ||
      modifiers.some(item => item !== "alt" && item !== "control" && item !== "shift")) invalid();
  return Object.freeze({ key: value.key, modifiers: Object.freeze([...modifiers]) });
}

function validateWaitRequest(value: unknown): Readonly<Record<string, unknown>> {
  if (!isRecord(value)) invalid();
  const scope = value.scope ?? "text";
  if (scope !== "text" && scope !== "html") invalid();
  timeout(value.timeoutMs);
  return Object.freeze({ scope, text: nonEmptyString(value.text, 64 * 1024) });
}

function readFetchResponse(value: unknown): PluginWebViewFetchResponse {
  if (!isRecord(value) || !Number.isInteger(value.status) || (value.status as number) < 0 ||
      (value.status as number) > 599 || !isRecord(value.headers)) invalidResponse();
  const headers: Record<string, string> = {};
  for (const [name, header] of Object.entries(value.headers)) {
    if (typeof header !== "string") invalidResponse();
    headers[name] = header;
  }
  return Object.freeze({
    body: readJsonValue(value, "body"),
    headers: Object.freeze(headers),
    status: value.status as number,
    url: readString(value, "url"),
  });
}

function readJsonValue(value: unknown, key: string): PluginJsonValue {
  if (!isRecord(value) || !(key in value) || !isJsonValue(value[key])) invalidResponse();
  const body = value[key];
  if (Buffer.byteLength(typeof body === "string" ? body : JSON.stringify(body)) > maximumBrowserResponseBytes) {
    throw new PluginManagerError("overloaded");
  }
  return body;
}

function readString(value: unknown, key: string): string {
  if (!isRecord(value) || typeof value[key] !== "string") invalidResponse();
  if (Buffer.byteLength(value[key]) > maximumBrowserResponseBytes) throw new PluginManagerError("overloaded");
  return value[key];
}

function ignoreResult(): void {}
function absoluteHttpUrl(value: unknown): string {
  const raw = nonEmptyString(value, contentLimits.upstreamUrlCharacters);
  try {
    const parsed = new URL(raw);
    if ((parsed.protocol !== "https:" && parsed.protocol !== "http:") || parsed.username || parsed.password) invalid();
    return parsed.toString();
  } catch { invalid(); }
}
function nonEmptyString(value: unknown, maximumLength: number): string {
  if (typeof value !== "string" || value.length === 0 || value.length > maximumLength) invalid();
  return value;
}
function finiteCoordinate(value: unknown): value is number {
  return typeof value === "number" && Number.isFinite(value) && value >= 0 && value <= 100_000;
}
function isJsonValue(value: unknown): value is PluginJsonValue {
  if (value === null || typeof value === "boolean" || typeof value === "string") return true;
  if (typeof value === "number") return Number.isFinite(value);
  if (Array.isArray(value)) return value.every(isJsonValue);
  return isRecord(value) && Object.values(value).every(isJsonValue);
}
function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
function isBrowserError(error: unknown): error is PluginBrowserSessionError {
  return isRecord(error) && error.name === "PluginBrowserSessionError" && typeof error.code === "string";
}
function invalid(): never { throw new PluginManagerError("invalid_request"); }
function invalidResponse(): never { throw new PluginManagerError("plugin_invalid_response"); }

const webViewKeys = new Set<PluginWebViewKey>([
  "Enter", "Tab", "Escape", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight",
  "PageUp", "PageDown", "Home", "End", "Backspace", "Delete",
]);
