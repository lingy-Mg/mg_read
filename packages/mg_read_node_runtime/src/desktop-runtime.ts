/**
 * Runtime Core and its private transports.
 *
 * Responsibilities:
 * - own the Node Runtime lifecycle, private loopback plane and Debug inspector;
 * - apply the app-owned upstream proxy only to Runtime-owned source HTTP;
 * - resolve source directories for the Flutter Supervisor without launching
 *   user-facing shell processes from the Job-managed Node child.
 *
 * Boundaries:
 * - paths in control responses are consumed only by the package Supervisor; public Facade results remain typed.
 * - the optional LAN inspector owns its typed inspection surface;
 */
import { contentLimits } from './content-limits.js';
import { createHash, randomUUID } from "node:crypto";
import {
  type IncomingMessage,
  type Server,
  type ServerResponse,
} from "node:http";
import type { Duplex } from "node:stream";
import { tmpdir } from "node:os";
import { resolve } from "node:path";

import {
  type JsonObject,
  type JsonValue,
  isRuntimeCancellationEnvelope,
  makeDevelopmentPluginEvent,
  makeError,
  makeResponse,
  parseRuntimeCancellation,
  parseRuntimeRequest,
  type RuntimeErrorCode,
  type RuntimeProtocolError,
  type RuntimeRequest,
} from "./protocol.js";
import { assertRuntimeEngine, runtimeEngineIdentity, protocolVersion, runtimeVersion } from "./runtime-version.js";
import { developmentPluginBuildFailureDebugLog, developmentPluginChangeFromManagerEvent, emitPluginManagerDiagnostic } from "./plugin-manager-events.js";
import {
  maxWebSocketControlFrameBytes,
  maxWebSocketOutboundQueueBytes,
  ServerWebSocketSession,
} from "./websocket.js";
import { RuntimeDebugHttpServer, RuntimeDebugLogBuffer, type RuntimeDebugHttpStatus } from "./debug-http.js";
import { createRuntimeDebugHttpServer } from "./debug-http-bridge.js";
import { DesktopBrowserSessionBroker } from "./desktop-browser-session.js";
import { requestPluginWebViewDebug, type PluginWebViewDebugRequest } from "./plugin-browser-session.js";
import { bindBrowserPriority, type BrowserPriority } from "./browser-work.js";
import { readDebugHttpEnabled } from "./debug-http-control.js";
import { RuntimeDebugHttpSettings } from "./debug-http-settings.js";
import { ConfigurablePluginHttpClient } from "./plugin-http-client.js";
import { readPluginHttpProxyConfiguration } from "./plugin-http-proxy-control.js";
import type {
  DesktopRuntimeReady,
  InFlightRequestsBySession,
  RuntimeDispatchResult,
  RuntimeHealthResponse,
  RuntimeHelloResponse,
  RuntimeInFlightRequest,
  RuntimePingResponse,
  RuntimeShutdownResponse,
  RuntimeStatusResponse,
} from "./desktop-runtime-types.js";
import { servePluginIconResource, servePluginTransferResource, serveSourceResource } from "./loopback-resources.js";
import {
  isPluginManagerError,
  PluginManager,
  PluginManagerError,
  type PluginManagerEvent,
} from "./plugin-manager.js";
import { pluginManagerErrorMessage } from "./plugin-manager-error-message.js";
import type { DesktopRuntimeOptions, DesktopRuntimeProgressSink } from "./desktop-runtime-options.js";
export type {
  DesktopRuntimeOptions,
  DesktopRuntimeProgress,
  DesktopRuntimeProgressSink,
} from "./desktop-runtime-options.js";
import {
  createInitializedPluginManager,
  reportRuntimeServiceReady,
  startLoopbackServer,
  startupProgressFromManagerEvent,
} from "./desktop-runtime-startup.js";
import { dispatchPluginEnabled, dispatchPluginUninstall, dispatchPluginUninstallAll } from "./plugin-uninstall-dispatch.js";
import {
  dispatchPluginDevelopmentPackage,
  dispatchPluginTransferRequest,
} from "./desktop-plugin-transfer-dispatch.js";
import { dispatchPluginStorageControl } from "./desktop-plugin-cache-dispatch.js";
import {
  dispatchSourceContent,
  dispatchSourceResourceDecode,
  dispatchSourceResourceResolve,
} from "./desktop-source-control-dispatch.js";
import { emitRuntimeDiagnostic, observeRuntimeDiagnostics } from "./runtime-diagnostics.js";
import { MAX_INLINE_RESULT_BYTES as MAX_INLINE_BYTES } from "./runtime-payload-limits.js";

export type { DesktopRuntimeReady } from "./desktop-runtime-types.js";

const LOOPBACK_HOST = "127.0.0.1";
const MAX_INFLIGHT_REQUESTS_PER_CONNECTION = 256;
const RUNTIME_CONTROL_METHOD = Object.freeze({
  debugHttpStatus: "runtime.debugHttp.status.v1",
  debugHttpSetEnabled: "runtime.debugHttp.setEnabled.v1",
  hello: "runtime.hello",
  pluginHttpProxyConfigure: "runtime.pluginHttpProxy.configure.v1",
  ping: "runtime.ping",
  status: "runtime.status.v1",
  pluginsCacheClear: "plugins.cache.clear.v1",
  pluginsCacheClearAll: "plugins.cache.clearAll.v1",
  pluginsCacheUsage: "plugins.cache.usage.v1",
  pluginsInstallationUsage: "plugins.installation.usage.v1",
  pluginsList: "plugins.list.v1",
  pluginsRecoveryConsume: "plugins.recovery.consume.v1",
  pluginsOpenCodeDirectory: "plugins.openCodeDirectory.v1",
  pluginsDevelopmentPackage: "plugins.development.package.v1",
  pluginsSetEnabled: "plugins.setEnabled.v1",
  pluginsUninstall: "plugins.uninstall.v1",
  pluginsUninstallAll: "plugins.uninstallAll.v1",
  pluginWebViewDebug: "plugins.webview.debug.v1",
  promoteBrowserWork: "runtime.browser.promote.v1",
  pluginsTransferList: "plugins.transfer.list.v2",
  pluginsTransferPlan: "plugins.transfer.plan.v2",
  pluginsTransferOffers: "plugins.transfer.offers.v1",
  pluginsTransferOfferPlan: "plugins.transfer.offers.plan.v1",
  pluginsTransferExport: "plugins.transfer.export.v2",
  pluginsTransferVerify: "plugins.transfer.verify.v2",
  sourceDiscover: "source.discover.v1",
  sourceSearch: "source.search.v1",
  sourceSearchSuggestions: "source.searchSuggestions.v1",
  sourceGetDetail: "source.getDetail.v1",
  sourceGetChapters: "source.getChapters.v1",
  sourceGetContent: "source.getContent.v1",
  sourceResourceDecode: "runtime.sourceResource.decode.v1",
  sourceResourceResolve: "runtime.sourceResource.resolve.v1",
  shutdown: "runtime.shutdown",
} as const);

const RUNTIME_CONTROL_CAPABILITIES = Object.freeze([
  RUNTIME_CONTROL_METHOD.ping,
  RUNTIME_CONTROL_METHOD.status,
  RUNTIME_CONTROL_METHOD.pluginHttpProxyConfigure,
  RUNTIME_CONTROL_METHOD.pluginsCacheUsage,
  RUNTIME_CONTROL_METHOD.pluginsInstallationUsage,
  RUNTIME_CONTROL_METHOD.pluginsCacheClear,
  RUNTIME_CONTROL_METHOD.pluginsCacheClearAll,
  RUNTIME_CONTROL_METHOD.pluginsList,
  RUNTIME_CONTROL_METHOD.pluginsRecoveryConsume,
  RUNTIME_CONTROL_METHOD.pluginsOpenCodeDirectory,
  RUNTIME_CONTROL_METHOD.pluginsDevelopmentPackage,
  RUNTIME_CONTROL_METHOD.pluginsSetEnabled,
  RUNTIME_CONTROL_METHOD.pluginsUninstall,
  RUNTIME_CONTROL_METHOD.pluginsUninstallAll,
  RUNTIME_CONTROL_METHOD.pluginWebViewDebug,
  RUNTIME_CONTROL_METHOD.promoteBrowserWork,
  RUNTIME_CONTROL_METHOD.pluginsTransferList,
  RUNTIME_CONTROL_METHOD.pluginsTransferPlan,
  RUNTIME_CONTROL_METHOD.pluginsTransferOffers,
  RUNTIME_CONTROL_METHOD.pluginsTransferOfferPlan,
  RUNTIME_CONTROL_METHOD.pluginsTransferExport,
  RUNTIME_CONTROL_METHOD.pluginsTransferVerify,
  RUNTIME_CONTROL_METHOD.sourceDiscover,
  RUNTIME_CONTROL_METHOD.sourceSearch,
  RUNTIME_CONTROL_METHOD.sourceSearchSuggestions,
  RUNTIME_CONTROL_METHOD.sourceGetDetail,
  RUNTIME_CONTROL_METHOD.sourceGetChapters,
  RUNTIME_CONTROL_METHOD.sourceGetContent,
  RUNTIME_CONTROL_METHOD.sourceResourceDecode,
  RUNTIME_CONTROL_METHOD.sourceResourceResolve,
  RUNTIME_CONTROL_METHOD.shutdown,
]);
const RUNTIME_RPC_PATH = "/v1/rpc";
const WEBSOCKET_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";

/** Result returned by the Runtime-owned Android Javet adapter. */
export type EmbeddedRuntimeResult =
  | { readonly ok: true; readonly result: JsonValue }
  | { readonly error: RuntimeProtocolError; readonly ok: false };

/**
 * A single desktop Node Runtime Core. Its HTTP and WebSocket endpoints are
 * Runtime internals; Flutter callers must use the Runtime Facade instead.
 */
export class DesktopRuntime {
  readonly #scheduled = new Map<string, BrowserPriority>();
  /** Immutable per-process identity; never reused by a restart. */
  readonly #bootId = randomUUID();

  /** Per-session cancellation state, bounded before a handler is scheduled. */
  readonly #inFlightRequests: InFlightRequestsBySession = new Map();

  /** Requested port captured at construction to avoid mutable launch options. */
  readonly #port: number;

  /** Runtime-owned plugin/data root, never exposed through Facade. */
  readonly #dataRoot: string;
  readonly #developmentPluginRoot: string | undefined;
  readonly #developmentNpmCli: string | undefined;
  readonly #pluginImportInboxRoot: string | undefined;

  /** Immutable platform-package seed directory, if this launch supplies one. */
  readonly #bundledPluginRoot: string | undefined;
  readonly #embedded: boolean;
  readonly #debugHttpAllowed: boolean;
  readonly #debugHttpSettings: RuntimeDebugHttpSettings;
  readonly #onProgress: DesktopRuntimeProgressSink;
  readonly #browserSession: DesktopRuntimeOptions["browserSession"];

  /** All currently open RPC sessions, closed before server shutdown. */
  readonly #sessions = new Set<ServerWebSocketSession>();
  #developmentEventRevision = 0;

  /** Fixed start timestamp included in the stdout readiness record. */
  readonly #startedAt = new Date().toISOString();
  #ready: DesktopRuntimeReady | undefined;
  #server: Server | undefined;
  #startPromise: Promise<DesktopRuntimeReady> | undefined;
  #stopPromise: Promise<void> | undefined;
  #pluginManager: PluginManager | undefined;
  readonly #pluginHttp = new ConfigurablePluginHttpClient({}, () => process.platform !== "android" ? (process.versions.bun ? "desktop-bun" : "desktop-node") : this.#embedded ? "android-javet" : "android-node-process");
  /** Optional, separately-bound Debug inspector; never carries Runtime RPC. */
  #debugHttp: RuntimeDebugHttpServer | undefined;
  #debugHttpConfiguredEnabled = false;
  readonly #debugLogs = new RuntimeDebugLogBuffer();
  #removeDebugDiagnosticObserver: (() => void) | undefined;
  constructor(options: DesktopRuntimeOptions = {}) {
    this.#port = options.port ?? 0;
    this.#dataRoot =
      options.dataRoot ??
      resolve(tmpdir(), "mgread-runtime-tests", process.pid.toString());
    this.#developmentPluginRoot = options.developmentPluginRoot;
    this.#developmentNpmCli = options.developmentNpmCli;
    this.#pluginImportInboxRoot = options.pluginImportInboxRoot;
    this.#bundledPluginRoot = options.bundledPluginRoot;
    this.#embedded = options.embedded ?? false;
    this.#debugHttpAllowed = options.debugHttpAllowed ?? false;
    this.#debugHttpSettings = new RuntimeDebugHttpSettings(this.#dataRoot);
    this.#onProgress = options.onProgress ?? (() => {});
    this.#browserSession = options.browserSession ?? (this.#embedded ? undefined : new DesktopBrowserSessionBroker(this.#bootId));
    this.#removeDebugDiagnosticObserver = observeRuntimeDiagnostics((record) => {
      if (!this.#debugHttp?.status().enabled) return;
      this.#debugLogs.append({
        category: "runtime.diagnostic", code: record.code,
        level: record.level === "warning" ? "warn" : record.level ?? "info",
        message: record.message,
        source: "runtime",
      });
    });
  }

  /**
   * Starts the bounded loopback server exactly once and returns its ready
   * record. Concurrent callers share the same promise rather than binding a
   * second listener or creating a second VM.
   */
  start(): Promise<DesktopRuntimeReady> {
    if (this.#ready !== undefined) {
      return Promise.resolve(this.#ready);
    }

    if (this.#startPromise === undefined) {
      this.#startPromise = this.#start();
    }

    return this.#startPromise;
  }

  /**
   * Dispatches one capability for the Runtime-owned Android Javet adapter.
   *
   * The adapter is inside the Runtime package and calls the same Core dispatch
   * path as the loopback WebSocket server. It does not expose a host callback,
   * a second VM, or an alternate plugin protocol to the main Flutter app.
   */
  async invokeEmbedded(
    method: string,
    params: JsonObject,
    deadlineUnixMs = Date.now() + 5_000,
    cancellation: AbortSignal = new AbortController().signal,
  ): Promise<EmbeddedRuntimeResult> {
    const request: RuntimeRequest = {
      bootId: this.#bootId,
      deadlineUnixMs: String(deadlineUnixMs),
      id: "android-embedded",
      idempotencyKey: method === RUNTIME_CONTROL_METHOD.shutdown ? "android-embedded-shutdown" : null,
      method,
      params,
      traceId: "trace:android-embedded",
      v: protocolVersion,
    };
    const dispatched = await this.#dispatch(request, cancellation);
    return "error" in dispatched
      ? { error: dispatched.error, ok: false }
      : { ok: true, result: dispatched.result };
  }

  /**
   * Stops all sessions, aborts pending handlers, and closes the listener once.
   * Concurrent stop requests share one cleanup operation.
   */
  stop(): Promise<void> {
    if (this.#stopPromise === undefined) {
      this.#stopPromise = this.#stop();
    }

    return this.#stopPromise;
  }

  /** Performs the single Core launch after `start` has claimed the promise. */
  async #start(): Promise<DesktopRuntimeReady> {
    assertRuntimeEngine(this.#embedded);

    const pluginManager = await createInitializedPluginManager(this.#dataRoot, {
      ...(this.#browserSession === undefined ? {} : { browserSession: this.#browserSession }),
      bundledPluginRoot: this.#bundledPluginRoot,
      embedded: this.#embedded,
      ...(this.#developmentPluginRoot === undefined
        ? {}
        : {
            developmentPluginRoot: this.#developmentPluginRoot,
            ...(this.#developmentNpmCli === undefined
              ? {}
              : { developmentNpmCli: this.#developmentNpmCli }),
          }),
      events: (event) => this.#handlePluginManagerEvent(event),
      debugLogEnabled: () => this.#debugHttp?.status().enabled === true,
      http: this.#pluginHttp,
      onProgress: this.#onProgress,
      pluginImportInboxRoot: this.#pluginImportInboxRoot,
    });
    this.#pluginManager = pluginManager;
    const serviceStartedAt = performance.now();
    if (this.#debugHttpAllowed) {
      this.#debugHttp = createRuntimeDebugHttpServer(
        this.#bootId,
        this.#debugLogs,
        (request) => this.#dispatch(request, new AbortController().signal),
      );
      this.#debugHttpConfiguredEnabled = await this.#debugHttpSettings.readEnabled();
      if (this.#debugHttpConfiguredEnabled) {
        try {
          await this.#debugHttp.setEnabled(true);
        } catch {
          emitRuntimeDiagnostic({
            code: "runtime_debug_http_port_unavailable",
            level: "warning",
            message: "固定调试检查器端口不可用。",
            type: "diagnostic",
          });
        }
      }
    }
    emitRuntimeDiagnostic({
      code: "plugin_runtime_initialized",
      level: "info",
      message: "标准 Node 插件运行时已初始化。",
      type: "diagnostic",
    });

    const startedServer = await startLoopbackServer({
      host: LOOPBACK_HOST,
      onHttp: (request, response) => this.#handleHttp(request, response),
      onUpgrade: (request, socket, head) => this.#handleUpgrade(request, socket, head),
      port: this.#port,
    });
    const server = startedServer.server;
    this.#server = server;

    const ready: DesktopRuntimeReady = Object.freeze({
      bootId: this.#bootId,
      host: LOOPBACK_HOST,
      nodeVersion: process.versions.node,
      ...runtimeEngineIdentity(),
      pid: process.pid,
      port: startedServer.port,
      protocolVersion,
      runtimeVersion,
      startedAt: this.#startedAt,
      type: "ready",
    });
    pluginManager.setResourceOrigin(`http://${LOOPBACK_HOST}:${startedServer.port}`);
    this.#ready = ready;
    reportRuntimeServiceReady(serviceStartedAt, this.#onProgress);
    return ready;
  }

  /** Mirrors plugin ctx.log only while the separately enabled Debug listener is live. */
  #handlePluginManagerEvent(event: PluginManagerEvent): void {
    if (event.code === "plugin_log_emitted") {
      if (event.logMessage !== undefined && this.#debugHttp?.status().enabled) {
        this.#debugLogs.append({
          category: event.logCategory ?? "plugin.custom",
          level: event.logLevel ?? "info",
          message: event.logMessage,
          source: "plugin",
          ...(event.pluginId === undefined ? {} : { pluginId: event.pluginId }),
        });
      }
      return;
    }
    const startupProgress = startupProgressFromManagerEvent(event);
    if (startupProgress !== undefined) this.#onProgress(startupProgress);
    const developmentChange = developmentPluginChangeFromManagerEvent(event);
    if (developmentChange !== undefined) {
      this.#developmentEventRevision += 1;
      const envelope = makeDevelopmentPluginEvent(
        this.#bootId,
        this.#developmentEventRevision,
        [developmentChange],
      );
      for (const session of this.#sessions) {
        if (!session.isClosed) this.#sendJson(session, envelope);
      }
      // Keep each raw build result in the transient inspector for source-level diagnosis.
      const buildFailureLog = developmentPluginBuildFailureDebugLog(event);
      if (buildFailureLog !== undefined && this.#debugHttp?.status().enabled) this.#debugLogs.append(buildFailureLog);
    }
    emitPluginManagerDiagnostic(event);
  }

  /** Projects the durable preference separately from the current listener state. */
  #debugHttpStatus(): RuntimeDebugHttpStatus {
    return this.#debugHttp?.status(this.#debugHttpConfiguredEnabled) ?? Object.freeze({
      configuredEnabled: this.#debugHttpConfiguredEnabled,
      enabled: false, endpoints: Object.freeze([]),
      startedAt: null,
      usingTemporaryPort: false,
    });
  }

  /** Performs ordered shutdown so handlers cannot outlive their transport. */
  async #stop(): Promise<void> {
    const server = this.#server;
    try {
      if (server !== undefined) {
        for (const session of [...this.#sessions]) {
          session.close(1001, "Runtime is stopping.");
        }
        this.#sessions.clear();
        this.#abortAllInFlightRequests();
        server.closeAllConnections();

        await new Promise<void>((resolve, reject) => {
          server.close((error) => {
            const code = (error as NodeJS.ErrnoException | undefined)?.code;
            if (error !== undefined && code !== "ERR_SERVER_NOT_RUNNING") {
              reject(error);
              return;
            }
            resolve();
          });
        });
        this.#server = undefined;
      }
    } catch (error) {
      throw error;
    } finally {
      await this.#debugHttp?.dispose();
      this.#debugHttp = undefined;
      this.#debugLogs.clear();
      this.#removeDebugDiagnosticObserver?.();
      this.#removeDebugDiagnosticObserver = undefined;
      await this.#pluginManager?.close();
      this.#pluginManager = undefined;
      await this.#pluginHttp.close();
    }
  }

  /** Serves no-store liveness/readiness checks on the Runtime loopback plane. */
  #handleHttp(request: IncomingMessage, response: ServerResponse): void {
    const url = new URL(request.url ?? "/", `http://${LOOPBACK_HOST}`);
    const finish = (_statusCode: number, _downloadedBytes = 0): void => {};
    const resourceMatch = /^\/v1\/source-resource\/([A-Za-z0-9_-]{16,})$/.exec(url.pathname);
    if (resourceMatch !== null && resourceMatch[1]!.length <= contentLimits.resourceTokenCharacters) {
      if (request.method !== "GET") { response.writeHead(405, { Allow: "GET" }); response.end(); finish(405); return; }
      void serveSourceResource(this.#pluginManager, resourceMatch[1]!, response, finish, request);
      return;
    }
    const iconMatch = /^\/v1\/plugin-icon\/([A-Za-z0-9_-]{32,128})$/.exec(url.pathname);
    if (iconMatch !== null) {
      if (request.method !== "GET") { response.writeHead(405, { Allow: "GET" }); response.end(); finish(405); return; }
      void servePluginIconResource(this.#pluginManager, iconMatch[1]!, response, finish);
      return;
    }
    const transferMatch = /^\/v2\/plugin-artifact\/([A-Za-z0-9_-]{32,128})$/.exec(url.pathname);
    if (transferMatch !== null) {
      if (request.method !== "GET") { response.writeHead(405, { Allow: "GET" }); response.end(); finish(405); return; }
      void servePluginTransferResource(this.#pluginManager, transferMatch[1]!, response, finish);
      return;
    }
    if (request.method !== "GET") {
      response.writeHead(405, { Allow: "GET" });
      response.end();
      finish(405);
      return;
    }

    if (url.pathname === "/health/live") {
      const live: RuntimeHealthResponse = {
        bootId: this.#bootId,
        nodeVersion: process.versions.node,
      ...runtimeEngineIdentity(),
        protocolVersion,
        runtimeVersion,
        status: "live",
      };
      this.#writeJson(response, 200, live);
      finish(200);
      return;
    }

    if (url.pathname === "/health/ready" && this.#ready !== undefined) {
      const ready: RuntimeHealthResponse = {
        bootId: this.#bootId,
        nodeVersion: process.versions.node,
      ...runtimeEngineIdentity(),
        protocolVersion,
        runtimeVersion,
        status: "ready",
      };
      this.#writeJson(response, 200, ready);
      finish(200);
      return;
    }

    this.#writeJson(response, 404, { code: "not_found" });
    finish(404);
  }

  /**
   * Completes the one internal WebSocket upgrade endpoint.
   *
   * It constructs the session before processing `head`, so bytes received with
   * the HTTP upgrade cannot bypass the same framing and request limits.
   */
  #handleUpgrade(request: IncomingMessage, socket: Duplex, head: Buffer): void {
    const url = new URL(request.url ?? "/", `http://${LOOPBACK_HOST}`);
    const key = request.headers["sec-websocket-key"];
    const upgrade = request.headers.upgrade;
    if (
      url.pathname !== RUNTIME_RPC_PATH ||
      typeof key !== "string" ||
      upgrade?.toLowerCase() !== "websocket"
    ) {
      this.#rejectUpgrade(socket, 400, "Invalid Runtime WebSocket upgrade.");
      return;
    }

    const accept = createHash("sha1")
      .update(`${key}${WEBSOCKET_GUID}`)
      .digest("base64");
    socket.write(
      [
        "HTTP/1.1 101 Switching Protocols",
        "Connection: Upgrade",
        "Upgrade: websocket",
        `Sec-WebSocket-Accept: ${accept}`,
        "",
        "",
      ].join("\r\n"),
    );

    let session: ServerWebSocketSession | undefined;
    session = new ServerWebSocketSession(socket, {
      onClosed: () => {
        if (session !== undefined) {
          this.#sessions.delete(session);
          this.#abortSessionRequests(session);
          this.#desktopBrowserBroker()?.detach(session);
        }
      },
      onText: (text) => {
        if (session !== undefined) {
          this.#handleWireText(session, text);
        }
      },
    });
    this.#sessions.add(session);
    this.#inFlightRequests.set(session, new Map());

    if (head.length > 0) {
      session.receive(head);
    }
  }

  /**
   * Validates and schedules one control envelope without serializing unrelated
   * requests on the same session. Each accepted request owns one abort signal.
   */
  #handleWireText(session: ServerWebSocketSession, text: string): void {
    let parsedJson: unknown;
    try {
      parsedJson = JSON.parse(text) as unknown;
    } catch {
      session.close(1007, "Runtime control frame must contain JSON.");
      return;
    }

    if (this.#desktopBrowserBroker()?.handleIncoming(session, parsedJson) === true) return;

    if (isRuntimeCancellationEnvelope(parsedJson)) {
      const parsedCancellation = parseRuntimeCancellation(parsedJson, this.#bootId);
      if (!parsedCancellation.ok) {
        this.#sendProtocolError(session, parsedCancellation.error);
        return;
      }
      this.#cancelRequest(session, parsedCancellation.cancellation.targetId);
      return;
    }

    const parsedRequest = parseRuntimeRequest(parsedJson, this.#bootId);
    if (!parsedRequest.ok) {
      this.#sendProtocolError(session, parsedRequest.error);
      return;
    }

    const request = parsedRequest.request;
    const requests = this.#inFlightRequests.get(session);
    if (requests === undefined || session.isClosed) {
      return;
    }
    if (requests.has(request.id)) {
      this.#sendProtocolError(
        session,
        this.#requestError(
          request,
          "invalid_request",
          "A Runtime request id may only be in flight once.",
        ),
      );
      return;
    }
    if (requests.size >= MAX_INFLIGHT_REQUESTS_PER_CONNECTION) {
      this.#sendProtocolError(
        session,
        this.#requestError(
          request,
          "overloaded",
          "The Runtime control plane is at its in-flight request limit.",
        ),
      );
      return;
    }

    const cancellation = new AbortController();
    const inFlight = Object.freeze({ cancellation });
    requests.set(request.id, inFlight);
    void this.#dispatchAsync(session, request, inFlight);
  }

  async #dispatchAsync(
    session: ServerWebSocketSession,
    request: RuntimeRequest,
    inFlight: RuntimeInFlightRequest,
  ): Promise<void> {
    // Yield before dispatch so parsing can keep accepting independent control
    // frames instead of a request-response lock serializing the connection.
    await Promise.resolve();
    if (inFlight.cancellation.signal.aborted || session.isClosed) {
      return;
    }

    let result: RuntimeDispatchResult;
    try {
      result = await this.#dispatch(
        request,
        inFlight.cancellation.signal,
      );
    } catch {
      result = {
        error: this.#requestError(
          request,
          "internal",
          "The Runtime could not complete the control request.",
        ),
      };
    }

    const requests = this.#inFlightRequests.get(session);
    if (requests?.get(request.id) !== inFlight) {
      return;
    }
    requests.delete(request.id);
    if (inFlight.cancellation.signal.aborted || session.isClosed) {
      return;
    }

    if ("error" in result) {
      this.#sendProtocolError(session, result.error);
      return;
    }
    if (request.method === RUNTIME_CONTROL_METHOD.hello) this.#desktopBrowserBroker()?.attach(session);
    this.#sendJson(session, makeResponse(this.#bootId, request, result.result));
  }

  #desktopBrowserBroker(): DesktopBrowserSessionBroker | undefined {
    return this.#browserSession instanceof DesktopBrowserSessionBroker ? this.#browserSession : undefined;
  }

  /**
   * Dispatches bootstrap and standard-plugin capabilities owned by Core.
   *
   * Future Runtime-owned capabilities extend this switch; they must preserve
   * deadline/cancellation checks and return JSON-compatible data rather than
   * creating an app-to-plugin callback or alternate transport path.
   */
  async #dispatch(
    request: RuntimeRequest,
    cancellation: AbortSignal,
  ): Promise<RuntimeDispatchResult> {
    if (cancellation.aborted) {
      return {
        error: this.#requestError(
          request,
          "cancelled",
          "The Runtime request was cancelled.",
        ),
      };
    }
    if (Number(request.deadlineUnixMs) <= Date.now()) {
      return {
        error: this.#requestError(
          request,
          "timeout",
          "The Runtime request deadline has elapsed.",
        ),
      };
    }
    switch (request.method) {
      case RUNTIME_CONTROL_METHOD.hello: {
        const hello: RuntimeHelloResponse = {
          bootId: this.#bootId,
          capabilities: this.#runtimeControlCapabilities,
          maxFrameBytes: maxWebSocketControlFrameBytes,
          maxInlineBytes: MAX_INLINE_BYTES,
          maxInFlightRequests: MAX_INFLIGHT_REQUESTS_PER_CONNECTION,
          maxOutboundQueueBytes: maxWebSocketOutboundQueueBytes,
          nodeVersion: process.versions.node,
      ...runtimeEngineIdentity(),
          protocolVersion,
          runtimeVersion,
          supportsCancellation: true,
        };
        return {
          result: hello,
        };
      }
      case RUNTIME_CONTROL_METHOD.ping: {
        const ping: RuntimePingResponse = {
          bootId: this.#bootId,
          nodeVersion: process.versions.node,
      ...runtimeEngineIdentity(),
          ok: true,
          runtimeVersion,
        };
        return {
          result: ping,
        };
      }
      case RUNTIME_CONTROL_METHOD.status: {
        if (Object.keys(request.params).length !== 0) {
          return {
            error: this.#requestError(
              request,
              "invalid_request",
              "The Runtime status query accepts no parameters.",
            ),
          };
        }
        const memory = process.memoryUsage();
        const plugins = await this.#pluginManager?.listInstalled();
        const status: RuntimeStatusResponse = {
          arch: process.arch,
          bootId: this.#bootId,
          memory: {
            arrayBuffers: memory.arrayBuffers,
            external: memory.external,
            heapTotal: memory.heapTotal,
            heapUsed: memory.heapUsed,
            rss: memory.rss,
          },
          nodeVersion: process.versions.node,
      ...runtimeEngineIdentity(),
          ok: true,
          platform: process.platform,
          plugins: plugins ?? [],
          runtimeVersion,
          runtimeKind: process.platform !== "android" ? (process.versions.bun ? "desktop-bun" : "desktop-node") : this.#embedded ? "android-javet" : "android-node-process",
          uptimeMs: Math.max(0, Math.floor(process.uptime() * 1000)),
        };
        return { result: status };
      }
      case RUNTIME_CONTROL_METHOD.pluginHttpProxyConfigure: {
        const configuration = readPluginHttpProxyConfiguration(request);
        if ("error" in configuration) return configuration;
        this.#pluginHttp.configure(configuration.proxyUrl);
        return { result: { enabled: configuration.proxyUrl !== undefined } };
      }
      case RUNTIME_CONTROL_METHOD.debugHttpSetEnabled:
        if (!this.#debugHttpAllowed) {
          return {
            error: this.#requestError(request, "method_not_found", "The Runtime method is not implemented."),
          };
        }
        {
          const enabled = readDebugHttpEnabled(request);
          if (typeof enabled !== "boolean") return enabled;
          try {
            await this.#debugHttpSettings.writeEnabled(enabled);
            this.#debugHttpConfiguredEnabled = enabled;
            if (!enabled) {
              await this.#debugHttp?.setEnabled(false);
              this.#debugLogs.clear();
            } else {
              try {
                await this.#debugHttp?.setEnabled(true);
              } catch {
                // The durable preference remains enabled so the next Runtime
                // start retries the fixed listener without breaking Runtime work.
              }
            }
            return { result: this.#debugHttpStatus() };
          } catch {
            return {
              error: this.#requestError(
                request,
                "internal",
                "The Runtime Debug HTTP setting could not be saved.",
              ),
            };
          }
        }
      case RUNTIME_CONTROL_METHOD.debugHttpStatus:
        if (!this.#debugHttpAllowed) {
          return {
            error: this.#requestError(request, "method_not_found", "The Runtime method is not implemented."),
          };
        }
        if (Object.keys(request.params).length !== 0) {
          return {
            error: this.#requestError(request, "invalid_request", "The Debug HTTP status query accepts no parameters."),
          };
        }
        return { result: this.#debugHttpStatus() };
      case RUNTIME_CONTROL_METHOD.pluginsList: {
        if (Object.keys(request.params).length !== 0) {
          return {
            error: this.#requestError(
              request,
              "invalid_request",
              "The installed-plugin query accepts no parameters.",
            ),
          };
        }
        const plugins = await this.#pluginManager?.listInstalled();
        return { result: plugins ?? [] };
      }
      case RUNTIME_CONTROL_METHOD.pluginsRecoveryConsume: {
        if (Object.keys(request.params).length !== 0) {
          return {
            error: this.#requestError(
              request,
              "invalid_request",
              "The plugin recovery query accepts no parameters.",
            ),
          };
        }
        const manager = this.#pluginManager;
        if (manager === undefined) {
          return {
            error: this.#requestError(
              request,
              "plugin_load_failed",
              "The plugin recovery summary is unavailable.",
            ),
          };
        }
        return { result: await manager.consumeStartupRecovery() };
      }
      case RUNTIME_CONTROL_METHOD.pluginsOpenCodeDirectory:
        return this.#dispatchPluginOpenCodeDirectory(request);
      case RUNTIME_CONTROL_METHOD.pluginsDevelopmentPackage:
        return dispatchPluginDevelopmentPackage(request, this.#pluginManager, this.#requestError.bind(this));
      case RUNTIME_CONTROL_METHOD.pluginsCacheUsage:
        return dispatchPluginStorageControl(
          request,
          this.#pluginManager,
          this.#requestError.bind(this),
          "cacheUsage",
        );
      case RUNTIME_CONTROL_METHOD.pluginsInstallationUsage:
        return dispatchPluginStorageControl(
          request,
          this.#pluginManager,
          this.#requestError.bind(this),
          "installationUsage",
        );
      case RUNTIME_CONTROL_METHOD.pluginsCacheClear:
        return dispatchPluginStorageControl(
          request,
          this.#pluginManager,
          this.#requestError.bind(this),
          "cacheClear",
        );
      case RUNTIME_CONTROL_METHOD.pluginsCacheClearAll:
        return dispatchPluginStorageControl(
          request,
          this.#pluginManager,
          this.#requestError.bind(this),
          "cacheClearAll",
        );
      case RUNTIME_CONTROL_METHOD.pluginsSetEnabled:
        return dispatchPluginEnabled(request, this.#pluginManager, this.#requestError.bind(this));
      case RUNTIME_CONTROL_METHOD.pluginsUninstall:
        return dispatchPluginUninstall(
          request,
          this.#pluginManager,
          this.#requestError.bind(this),
          cancellation,
        );
      case RUNTIME_CONTROL_METHOD.pluginsUninstallAll:
        return dispatchPluginUninstallAll(
          request,
          this.#pluginManager,
          this.#requestError.bind(this),
          cancellation,
        );
      case RUNTIME_CONTROL_METHOD.pluginWebViewDebug:
        return this.#dispatchPluginWebViewDebug(request, cancellation);
      case RUNTIME_CONTROL_METHOD.promoteBrowserWork: {
        const { ticket, priority } = request.params;
        if (typeof ticket !== "string" || typeof priority !== "number" || !Number.isInteger(priority) ||
            priority < 0 || priority > 3 || Object.keys(request.params).length !== 2) {
          return { error: this.#requestError(request, "invalid_request", "Invalid priority update.") };
        }
        const scheduled = this.#scheduled.get(ticket);
        if (scheduled) scheduled.value = Math.min(scheduled.value, priority);
        return { result: { accepted: scheduled !== undefined } };
      }
      case RUNTIME_CONTROL_METHOD.pluginsTransferList:
      case RUNTIME_CONTROL_METHOD.pluginsTransferPlan:
      case RUNTIME_CONTROL_METHOD.pluginsTransferOffers:
      case RUNTIME_CONTROL_METHOD.pluginsTransferOfferPlan:
      case RUNTIME_CONTROL_METHOD.pluginsTransferExport:
      case RUNTIME_CONTROL_METHOD.pluginsTransferVerify:
        return dispatchPluginTransferRequest(request, this.#pluginManager, this.#requestError.bind(this));
      case RUNTIME_CONTROL_METHOD.sourceDiscover:
      case RUNTIME_CONTROL_METHOD.sourceSearch:
      case RUNTIME_CONTROL_METHOD.sourceSearchSuggestions:
      case RUNTIME_CONTROL_METHOD.sourceGetDetail:
      case RUNTIME_CONTROL_METHOD.sourceGetChapters:
      case RUNTIME_CONTROL_METHOD.sourceGetContent: {
        // Private Facade metadata must never be forwarded to a source.
        const { browserTicket, browserPriority, ...params } = request.params;
        if (browserTicket === undefined && browserPriority === undefined) {
          return dispatchSourceContent(request, this.#pluginManager, this.#requestError.bind(this), cancellation);
        }
        if (typeof browserTicket !== "string" || !/^[a-zA-Z0-9:._-]{1,128}$/u.test(browserTicket) ||
            this.#scheduled.has(browserTicket) || typeof browserPriority !== "number" ||
            !Number.isInteger(browserPriority) || browserPriority < 0 || browserPriority > 3) {
          return { error: this.#requestError(request, "invalid_request", "Invalid browser scheduling metadata.") };
        }
        const priority = { value: browserPriority };
        this.#scheduled.set(browserTicket, priority);
        const signal = AbortSignal.any([cancellation]);
        bindBrowserPriority(signal, priority);
        try {
          return await dispatchSourceContent({ ...request, params }, this.#pluginManager, this.#requestError.bind(this), signal);
        } finally {
          this.#scheduled.delete(browserTicket);
        }
      }
      case RUNTIME_CONTROL_METHOD.sourceResourceResolve:
        return dispatchSourceResourceResolve(request, this.#pluginManager, this.#requestError.bind(this));
      case RUNTIME_CONTROL_METHOD.sourceResourceDecode:
        return dispatchSourceResourceDecode(
          request,
          this.#requestError.bind(this),
        );
      case RUNTIME_CONTROL_METHOD.shutdown:
        if (
          request.idempotencyKey === undefined ||
          request.idempotencyKey === null ||
          request.idempotencyKey.length === 0
        ) {
          return {
            error: this.#requestError(
              request,
              "invalid_request",
              "Runtime shutdown requires an idempotency key.",
            ),
          };
        }

        setImmediate(() => {
          void this.stop().catch(() => {
            // Shutdown failures cannot be sent after the transport closes.
          });
        });
        return { result: { accepted: true } satisfies RuntimeShutdownResponse };
      default:
        return {
          error: this.#requestError(
            request,
            "method_not_found",
            "The Runtime method is not implemented.",
          ),
        };
    }
  }

  async #dispatchPluginWebViewDebug(
    request: RuntimeRequest,
    cancellation: AbortSignal,
  ): Promise<RuntimeDispatchResult> {
    const params = request.params as Partial<PluginWebViewDebugRequest>;
    if (
      Object.keys(request.params).length !== 3 ||
      typeof params.pluginId !== "string" ||
      typeof params.pluginName !== "string" ||
      (params.action !== "enter" && params.action !== "show" && params.action !== "exit")
    ) {
      return {
        error: this.#requestError(request, "invalid_request", "The source WebView debug request is invalid."),
      };
    }
    try {
      await requestPluginWebViewDebug(
        this.#browserSession,
        params.pluginId,
        params.pluginName,
        params.action,
        cancellation,
        request.deadlineUnixMs,
      );
      return { result: { accepted: true, action: params.action, version: 1 } };
    } catch (error) {
      if (isPluginManagerError(error)) {
        return { error: this.#requestError(request, error.code, pluginManagerErrorMessage(error.code)) };
      }
      return { error: this.#requestError(request, "internal", "The source WebView debug request failed.") };
    }
  }

  /** Opens an internal source directory and returns only its stable kind. */
  async #dispatchPluginOpenCodeDirectory(
    request: RuntimeRequest,
  ): Promise<RuntimeDispatchResult> {
    if (
      Object.keys(request.params).length !== 1 ||
      typeof request.params.pluginId !== "string"
    ) {
      return {
        error: this.#requestError(
          request,
          "invalid_request",
          "The source directory request is invalid.",
        ),
      };
    }
    if (process.platform !== "win32" && process.platform !== "darwin") {
      return {
        error: this.#requestError(
          request,
          "unsupported",
          "Opening source directories is available on desktop only.",
        ),
      };
    }
    try {
      const manager = this.#pluginManager;
      if (manager === undefined) throw new PluginManagerError("plugin_load_failed");
      const directory = await manager.resolveCodeDirectory(request.params.pluginId);
      // The absolute path is an internal Supervisor hand-off only. The
      // Flutter Facade consumes the kind and opens the path from its own
      // desktop process, so the application layer never observes it.
      return {
        result: {
          directory: directory.directory,
          kind: directory.kind,
        },
      };
    } catch (error) {
      if (isPluginManagerError(error)) {
        return {
          error: this.#requestError(
            request,
            error.code,
            pluginManagerErrorMessage(error.code),
          ),
        };
      }
      return {
        error: this.#requestError(
          request,
          "internal",
          "The source directory could not be opened.",
        ),
      };
    }
  }

  /** Returns the versioned product capability list negotiated by the Facade. */
  get #runtimeControlCapabilities(): readonly string[] {
    return RUNTIME_CONTROL_CAPABILITIES;
  }

  /** Writes a minimal HTTP rejection before destroying an invalid upgrade. */
  #rejectUpgrade(socket: Duplex, status: number, message: string): void {
    socket.write(
      [
        `HTTP/1.1 ${status} Bad Request`,
        "Connection: close",
        "Content-Type: text/plain; charset=utf-8",
        `Content-Length: ${Buffer.byteLength(message)}`,
        "",
        message,
      ].join("\r\n"),
    );
    socket.destroy();
  }

  /** Serializes a known JSON-safe envelope within the session's frame budget. */
  #sendJson(session: ServerWebSocketSession, value: JsonObject): void {
    try {
      session.sendText(JSON.stringify(value));
    } catch {
      session.close(1011, "Runtime could not encode a control response.");
    }
  }

  /** Sends a correlated error, or closes if the envelope had no safe identity. */
  #sendProtocolError(
    session: ServerWebSocketSession,
    error: RuntimeProtocolError,
  ): void {
    const response = makeError(this.#bootId, error);
    if (response === undefined) {
      session.close(1002, "Runtime request envelope is invalid.");
      return;
    }
    this.#sendJson(session, response);
  }

  /** Cancels only the target request owned by the same WebSocket session. */
  #cancelRequest(session: ServerWebSocketSession, targetId: string): void {
    const requests = this.#inFlightRequests.get(session);
    const inFlight = requests?.get(targetId);
    if (inFlight === undefined) {
      return;
    }
    requests?.delete(targetId);
    inFlight.cancellation.abort();
  }

  /** Releases all cancellation state when one session closes. */
  #abortSessionRequests(session: ServerWebSocketSession): void {
    const requests = this.#inFlightRequests.get(session);
    this.#inFlightRequests.delete(session);
    if (requests === undefined) {
      return;
    }
    for (const inFlight of requests.values()) {
      inFlight.cancellation.abort();
    }
    requests.clear();
  }

  /** Releases every request before the server listener is closed. */
  #abortAllInFlightRequests(): void {
    for (const session of this.#inFlightRequests.keys()) {
      this.#abortSessionRequests(session);
    }
  }

  /** Creates an error tied to a request that was already fully validated. */
  #requestError(
    request: RuntimeRequest,
    code: RuntimeErrorCode,
    message: string,
  ): RuntimeProtocolError {
    return {
      code,
      message,
      requestId: request.id,
      traceId: request.traceId,
    };
  }

  /** Writes a no-store HTTP JSON response without accepting request bodies. */
  #writeJson(response: ServerResponse, status: number, body: JsonObject): void {
    const payload = JSON.stringify(body);
    response.writeHead(status, {
      "Cache-Control": "no-store",
      "Content-Length": Buffer.byteLength(payload),
      "Content-Type": "application/json; charset=utf-8",
    });
    response.end(payload);
  }
}
