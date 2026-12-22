/**
 * Runtime-owned browser session capability for source requests.
 *
 * Responsibilities:
 * - validate the versioned plugin request before it reaches a platform host;
 * - preserve invocation cancellation/deadline and map host failures to stable errors.
 * - permit up to 10 MiB of UTF-8 response body across supported platform providers.
 *
 * Notes:
 * - this file does not launch a browser or persist browser state;
 * - platform providers keep one page per plugin for the new webview API;
 * - legacy v1 sessions continue to use their session key and origin boundary.
 */
import { contentLimits } from './content-limits.js';
import { Buffer } from "node:buffer";

import { background, BrowserQueue, browserWork, currentLease } from "./browser-work.js";
import { PluginManagerError } from "./plugin-manager-contract.js";

export const maximumBrowserRequestBytes = 64 * 1024;
export const maximumBrowserResponseBytes = 10 * 1024 * 1024;
export const maximumBrowserTimeoutMs = 120_000;

export interface PluginBrowserSessionRequest {
  readonly body: string | null;
  readonly headers: Readonly<Record<string, string>>;
  readonly interaction: "allow" | "silent";
  readonly maxResponseBytes: number;
  readonly method: "GET" | "POST";
  readonly presentation: "hidden" | "visible";
  readonly sessionKey: string;
  readonly timeoutMs: number;
  /** `webview` = same-origin fetch, `html` = rendered page HTML, `http` = host Cookie/UA HTTP. */
  readonly transport: "html" | "http" | "webview";
  readonly url: string;
  readonly version: 1;
}

export type PluginBrowserSessionInteraction =
  | "coordinates"
  | "native-input"
  | "control-click";

export interface PluginBrowserSessionInteractionRequest {
  readonly action: PluginBrowserSessionInteraction;
  readonly presentation: "hidden" | "visible";
  readonly selector: string;
  readonly sessionKey: string;
  readonly text?: string;
  readonly timeoutMs: number;
  readonly url: string;
  readonly version: 1;
}

export interface PluginBrowserSessionResponse {
  readonly body: string;
  readonly finalUrl: string;
  readonly headers: Readonly<Record<string, string>>;
  /** Exact host WebView UA, available only for forwarding to a media proxy. */
  readonly sessionUserAgent?: string;
  readonly status: number;
  readonly version: 1;
}

export interface PluginBrowserSessionInteractionResponse {
  readonly accepted: boolean;
  readonly action: PluginBrowserSessionInteraction;
  readonly height?: number;
  readonly width?: number;
  readonly x?: number;
  readonly y?: number;
  readonly version: 1;
}

export type PluginBrowserHostRequest = (PluginBrowserSessionRequest & {
  readonly operation: "request";
  readonly pluginId: string;
  readonly signal: AbortSignal;
}) | (PluginBrowserSessionInteractionRequest & {
  readonly operation: "interaction";
  readonly pluginId: string;
  readonly signal: AbortSignal;
}) | PluginWebViewHostRequest | PluginWebViewDebugRequest;

export type PluginWebViewOperation =
  | "page.open"
  | "page.release"
  | "page.show"
  | "page.hide"
  | "page.close"
  | "page.navigate"
  | "page.evaluate"
  | "page.html"
  | "page.fetch"
  | "page.cdp"
  | "page.click"
  | "page.input"
  | "page.key"
  | "page.waitText"
  | "page.getUrl";

export interface PluginWebViewHostRequest {
  readonly operation: PluginWebViewOperation;
  readonly pluginId: string;
  readonly pluginName: string;
  readonly signal: AbortSignal;
  readonly timeoutMs: number;
  readonly version: 1;
  readonly [key: string]: unknown;
}

export type PluginWebViewDebugAction = "enter" | "show" | "exit";

export interface PluginWebViewDebugRequest {
  readonly action: PluginWebViewDebugAction;
  readonly operation: "debug";
  readonly pluginId: string;
  readonly pluginName: string;
  readonly signal: AbortSignal;
  readonly timeoutMs: number;
  readonly version: 1;
}

export type PluginBrowserHostResponse =
  | PluginBrowserSessionResponse
  | PluginBrowserSessionInteractionResponse;

export interface PluginBrowserSessionProvider {
  request(request: PluginBrowserHostRequest): Promise<unknown>;
}

export class PluginBrowserSessionError extends Error {
  constructor(
    readonly code:
      | "cancelled"
      | "interaction_required"
      | "overloaded"
      | "plugin_execution_failed"
      | "timeout"
      | "unsupported",
  ) {
    super("The host browser session could not complete the request.");
    this.name = "PluginBrowserSessionError";
  }
}

const pluginBrowserSessionErrorCodes = new Set<PluginBrowserSessionError["code"]>([
  "cancelled",
  "interaction_required",
  "overloaded",
  "plugin_execution_failed",
  "timeout",
  "unsupported",
]);

/** Reads the return-value error envelope used by embedded Android providers. */
export function browserSessionErrorCode(value: unknown): PluginBrowserSessionError["code"] | undefined {
  if (value === null || typeof value !== "object") return undefined;
  const code = (value as { readonly __mgreadBrowserSessionError?: unknown }).__mgreadBrowserSessionError;
  return typeof code === "string" && pluginBrowserSessionErrorCodes.has(code as PluginBrowserSessionError["code"])
    ? code as PluginBrowserSessionError["code"]
    : undefined;
}

/** Accepts the same stable error envelope across separate embedded module realms. */
function isPluginBrowserSessionError(error: unknown): error is { readonly code: PluginBrowserSessionError["code"] } {
  if (error instanceof PluginBrowserSessionError) return true;
  if (error === null || typeof error !== "object") return false;
  if ("name" in error && error.name !== "PluginBrowserSessionError") return false;
  const code = (error as { readonly code?: unknown }).code;
  return typeof code === "string" && pluginBrowserSessionErrorCodes.has(code as PluginBrowserSessionError["code"]);
}

export async function requestPluginBrowserSession(
  provider: PluginBrowserSessionProvider | undefined,
  pluginId: string,
  request: unknown,
  invocationSignal: AbortSignal,
  deadlineUnixMs: string,
): Promise<PluginBrowserSessionResponse> {
  if (provider === undefined) throw new PluginManagerError("unsupported");
  const validated = validateRequest(request);
  const response = await sendBrowserRequest(provider, pluginId, { ...validated, operation: "request" },
    invocationSignal, deadlineUnixMs);
  return validateResponse(response, validated);
}

export async function requestPluginBrowserInteraction(
  provider: PluginBrowserSessionProvider | undefined,
  pluginId: string,
  request: unknown,
  invocationSignal: AbortSignal,
  deadlineUnixMs: string,
): Promise<PluginBrowserSessionInteractionResponse> {
  if (provider === undefined) throw new PluginManagerError("unsupported");
  const validated = validateInteractionRequest(request);
  const response = await sendBrowserRequest(provider, pluginId, { ...validated, operation: "interaction" },
    invocationSignal, deadlineUnixMs);
  return validateInteractionResponse(response, validated.action);
}

async function sendBrowserRequest(
  provider: PluginBrowserSessionProvider, pluginId: string,
  value: (PluginBrowserSessionRequest & { operation: "request" }) |
    (PluginBrowserSessionInteractionRequest & { operation: "interaction" }),
  invocationSignal: AbortSignal, deadlineUnixMs: string,
): Promise<unknown> {
  const work = browserWork(provider, pluginId);
  const scope = { signal: invocationSignal, deadlineUnixMs };
  const independentHttp = value.operation === "request" && value.transport === "http" && value.presentation === "hidden";
  if (!independentHttp) work.checkIndependent();
  const lease = currentLease.getStore();
  if (lease?.owner === work && !lease.active) throw new PluginManagerError("cancelled");
  const queue = independentHttp ? new BrowserQueue() : work.queue;
  return queue.run(lease?.owner === work ? lease.scope : scope, value.timeoutMs, async (signal, deadline) => {
    if (background(scope) && value.presentation === "visible") throw new PluginManagerError("interaction_required");
    if (value.operation === "interaction" || value.transport !== "http") work.moved(scope);
    try {
      const response = await provider.request(Object.freeze({
        ...value, signal, pluginId, timeoutMs: Math.max(1, deadline - Date.now()),
        ...(background(scope) ? { background: true } : {}),
      }));
      const code = browserSessionErrorCode(response);
      if (code) throw new PluginManagerError(code);
      return response;
    } catch (error) {
      if (error instanceof PluginManagerError) throw error;
      if (isPluginBrowserSessionError(error)) throw new PluginManagerError(error.code);
      throw new PluginManagerError("plugin_execution_failed");
    }
  });
}

export async function requestPluginWebViewDebug(
  provider: PluginBrowserSessionProvider | undefined,
  pluginId: string,
  pluginName: string,
  action: PluginWebViewDebugAction,
  invocationSignal: AbortSignal,
  deadlineUnixMs: string,
): Promise<void> {
  if (provider === undefined) throw new PluginManagerError("unsupported");
  if (!/^[a-z0-9]+(?:[._-][a-z0-9]+)+$/u.test(pluginId) ||
      pluginName.length === 0 || pluginName.length > 128 ||
      (action !== "enter" && action !== "show" && action !== "exit")) invalid();
  const remainingMs = Number(deadlineUnixMs) - Date.now();
  if (invocationSignal.aborted) throw new PluginManagerError("cancelled");
  if (!Number.isFinite(remainingMs) || remainingMs <= 0) throw new PluginManagerError("timeout");
  const timeoutMs = Math.max(1, Math.min(maximumBrowserTimeoutMs, remainingMs));
  const timeoutSignal = AbortSignal.timeout(timeoutMs);
  const signal = AbortSignal.any([invocationSignal, timeoutSignal]);
  try {
    const response = await provider.request(Object.freeze({
      action,
      operation: "debug",
      pluginId,
      pluginName,
      signal,
      timeoutMs,
      version: 1,
    } satisfies PluginWebViewDebugRequest));
    if (!isRecord(response) || response.version !== 1 || response.accepted !== true || response.action !== action) invalidResponse();
  } catch (error) {
    if (error instanceof PluginManagerError) throw error;
    if (isPluginBrowserSessionError(error)) throw new PluginManagerError(error.code);
    if (signal.aborted) throw new PluginManagerError(invocationSignal.aborted ? "cancelled" : "timeout");
    throw new PluginManagerError("plugin_execution_failed");
  }
}

function validateRequest(value: unknown): PluginBrowserSessionRequest {
  if (!isRecord(value) || encodedBytes(value) > maximumBrowserRequestBytes) invalid();
  if (value.version !== 1 || !/^[A-Za-z0-9._-]{1,64}$/u.test(value.sessionKey as string)) invalid();
  if (value.method !== "GET" && value.method !== "POST") invalid();
  if (value.interaction !== "allow" && value.interaction !== "silent") invalid();
  if (value.presentation !== "hidden" && value.presentation !== "visible") invalid();
  if (value.transport !== "http" && value.transport !== "html" && value.transport !== "webview") invalid();
  const timeoutMs = boundedInteger(value.timeoutMs, 1_000, maximumBrowserTimeoutMs);
  const maxResponseBytes = boundedInteger(value.maxResponseBytes, 1, maximumBrowserResponseBytes);
  if (value.body !== null && typeof value.body !== "string") invalid();
  if (value.method === "GET" && value.body !== null) invalid();
  const url = secureUrl(value.url);
  const headers = validateHeaders(value.headers, url);
  return Object.freeze({
    body: value.body as string | null,
    headers,
    interaction: value.interaction,
    maxResponseBytes,
    method: value.method,
    presentation: value.presentation,
    sessionKey: value.sessionKey as string,
    timeoutMs,
    transport: value.transport,
    url: url.toString(),
    version: 1,
  });
}

function validateResponse(
  value: unknown,
  request: PluginBrowserSessionRequest,
): PluginBrowserSessionResponse {
  if (!isRecord(value) || value.version !== 1) invalidResponse();
  if (!Number.isInteger(value.status) || (value.status as number) < 100 || (value.status as number) > 599) invalidResponse();
  if (typeof value.body !== "string" || Buffer.byteLength(value.body, "utf8") > request.maxResponseBytes) {
    throw new PluginManagerError("overloaded");
  }
  const requestUrl = new URL(request.url);
  let finalUrl: URL;
  try { finalUrl = secureUrl(value.finalUrl); } catch { invalidResponse(); }
  if (finalUrl.origin !== requestUrl.origin) invalidResponse();
  const headers = validateResponseHeaders(value.headers);
  const sessionUserAgent = value.sessionUserAgent;
  if (sessionUserAgent !== undefined && (typeof sessionUserAgent !== "string" || sessionUserAgent.length === 0 || sessionUserAgent.length > 1024)) {
    invalidResponse();
  }
  return Object.freeze({
    body: value.body,
    finalUrl: finalUrl.toString(),
    headers,
    ...(sessionUserAgent === undefined ? {} : { sessionUserAgent }),
    status: value.status as number,
    version: 1,
  });
}

function validateInteractionRequest(value: unknown): PluginBrowserSessionInteractionRequest {
  if (!isRecord(value) || encodedBytes(value) > maximumBrowserRequestBytes) invalid();
  if (value.version !== 1 || !/^[A-Za-z0-9._-]{1,64}$/u.test(value.sessionKey as string)) invalid();
  if (value.action !== "coordinates" && value.action !== "native-input" && value.action !== "control-click") invalid();
  if (value.presentation !== "hidden" && value.presentation !== "visible") invalid();
  if (typeof value.selector !== "string" || value.selector.length === 0 || value.selector.length > 512) invalid();
  const timeoutMs = boundedInteger(value.timeoutMs, 1_000, maximumBrowserTimeoutMs);
  const url = secureUrl(value.url);
  if (value.action === "native-input" && (typeof value.text !== "string" || value.text.length > 16 * 1024)) invalid();
  if (value.action !== "native-input" && value.text !== undefined) invalid();
  return Object.freeze({
    action: value.action,
    presentation: value.presentation,
    selector: value.selector,
    sessionKey: value.sessionKey as string,
    ...(value.text === undefined ? {} : { text: value.text as string }),
    timeoutMs,
    url: url.toString(),
    version: 1,
  });
}

function validateInteractionResponse(
  value: unknown,
  action: PluginBrowserSessionInteraction,
): PluginBrowserSessionInteractionResponse {
  if (!isRecord(value) || value.version !== 1 || value.action !== action || value.accepted !== true) invalidResponse();
  if (action !== "coordinates") {
    return Object.freeze({ accepted: true, action, version: 1 });
  }
  for (const key of ["x", "y", "width", "height"] as const) {
    if (typeof value[key] !== "number" || !Number.isFinite(value[key]) || value[key] < 0 || value[key] > 100_000) invalidResponse();
  }
  return Object.freeze({
    accepted: true,
    action,
    height: value.height as number,
    width: value.width as number,
    x: value.x as number,
    y: value.y as number,
    version: 1,
  });
}

const requestHeaderNames = new Set(["accept", "accept-language", "content-type", "origin", "referer"]);
const responseHeaderNames = new Set(["cache-control", "content-type", "etag", "expires", "last-modified"]);

function validateHeaders(value: unknown, url: URL): Readonly<Record<string, string>> {
  if (!isRecord(value) || Object.keys(value).length > 16) invalid();
  const result: Record<string, string> = {};
  for (const [name, header] of Object.entries(value)) {
    const normalized = name.toLowerCase();
    if (!requestHeaderNames.has(normalized) || typeof header !== "string" || header.length > 1024) invalid();
    if (normalized === "origin" || normalized === "referer") {
      try { if (new URL(header, url).origin !== url.origin) invalid(); } catch { invalid(); }
    }
    result[normalized] = header;
  }
  return Object.freeze(result);
}

function validateResponseHeaders(value: unknown): Readonly<Record<string, string>> {
  if (!isRecord(value) || Object.keys(value).length > 16) invalidResponse();
  const result: Record<string, string> = {};
  for (const [name, header] of Object.entries(value)) {
    const normalized = name.toLowerCase();
    if (!responseHeaderNames.has(normalized) || typeof header !== "string" || header.length > 1024) invalidResponse();
    result[normalized] = header;
  }
  return Object.freeze(result);
}

function secureUrl(value: unknown): URL {
  if (typeof value !== "string" || value.length > contentLimits.upstreamUrlCharacters) invalid();
  try {
    const url = new URL(value);
    if (url.protocol !== "https:" || url.username !== "" || url.password !== "") invalid();
    return url;
  } catch {
    invalid();
  }
}

function boundedInteger(value: unknown, minimum: number, maximum: number): number {
  if (!Number.isSafeInteger(value) || (value as number) < minimum || (value as number) > maximum) invalid();
  return value as number;
}

function encodedBytes(value: unknown): number {
  try { return Buffer.byteLength(JSON.stringify(value), "utf8"); } catch { invalid(); }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function invalid(): never { throw new PluginManagerError("invalid_request"); }
function invalidResponse(): never { throw new PluginManagerError("plugin_invalid_response"); }
