/**
 * The single source-facing declaration for the MgRead Plugin API v1 context.
 *
 * This package is type-only. Runtime owns the implementation and validation;
 * source packages must import these types instead of redeclaring projections.
 * These context APIs are Node-facing. Native initialization ABI v3 uses the same content
 * semantics with plugin-owned HTTP/cache; see native-source-contract.md.
 */

/** Source-owned availability; omitted metadata means available. Blocks discovery/search only. */
export type PluginSourceState = "available" | "disabled" | "invalid";

export type PluginJsonValue =
  | null
  | boolean
  | number
  | string
  | readonly PluginJsonValue[]
  | { readonly [key: string]: PluginJsonValue };

export type PluginJsonObject = { readonly [key: string]: PluginJsonValue };

/** Optional whole-group catalog loading. Export `deferredGroups = true` to opt in.
 * Runtime negotiates support; without supportsDeferredGroups return the legacy
 * complete catalog. groupId requests one complete group, never an episode page.
 * A deferred group has deferred:true and episodes:[]; omitted deferred means loaded.
 * refresh bypasses the source's catalog cache. Group IDs must survive reordering.
 */
export interface PluginChaptersRequest {
  readonly supportsAudioUsage?: boolean;
  readonly id: string;
  readonly groupId?: string;
  readonly supportsDeferredGroups?: boolean;
  readonly refresh?: boolean;
}

/** Only the interactive audio player supplies playbackSession. An opted-in
 * source may return audioUsage beside a session-only audio media resource. */
export type PluginAudioContentRequest = {
  readonly id: string;
  readonly chapterId: string;
  readonly playbackSession?: string;
};
export type PluginAudioUsageOffer = {
  /** Opaque per-account and collection consent scope. Never put credentials here. */
  readonly scope: string;
  readonly notice: string;
  readonly remainingMs: number | null;
};
/** Monotonic cumulative time weighted by playback speed. Open follows explicit
 * user consent. Prefetch, buffering, pauses and seeks never add time. */
export type PluginAudioUsageEvent = {
  readonly session: string;
  readonly scope: string;
  readonly action: 'open' | 'sample' | 'settle' | 'close';
  readonly playedMs: number;
};
export type PluginAudioUsageReply = {
  readonly status: 'ok' | 'stop';
  readonly remainingMs: number | null;
  readonly message: string | null;
};
export type PluginAudioUsageHandler = (event: PluginAudioUsageEvent) => Promise<PluginAudioUsageReply>;

export interface PluginWebViewCallOptions {
  readonly timeoutMs?: number;
}

export interface PluginWebViewOpenOptions extends PluginWebViewCallOptions {
  readonly visible?: boolean;
}

export interface PluginWebViewTaskOptions extends PluginWebViewOpenOptions {
  /** Opt in to native hidden input for this callback on Windows or Android.
   * Incompatible with visible:true, show(), hide() and network:"source".
   * Unsupported hosts reject before running the callback.
   */
  readonly input?: "headless";
  /** Hidden anonymous reads only. Android follows the app's explicit source
   * HTTP network setting when configured. Desktop keeps its usual network.
   * No visible:true, input, show/hide, close, native input or raw CDP.
   * Do not depend on login state or retry the callback on unsupported hosts.
   */
  readonly network?: "source";
}

export type PluginWebViewKey =
  | "Enter" | "Tab" | "Escape"
  | "ArrowUp" | "ArrowDown" | "ArrowLeft" | "ArrowRight"
  | "PageUp" | "PageDown" | "Home" | "End"
  | "Backspace" | "Delete";

export interface PluginWebViewFetchRequest {
  readonly url: string;
  readonly method?: string;
  readonly headers?: Readonly<Record<string, string>>;
  readonly body?: string | null;
  readonly responseType?: "text" | "json" | "base64";
  readonly timeoutMs?: number;
}

export interface PluginWebViewFetchResponse {
  readonly body: PluginJsonValue;
  readonly headers: Readonly<Record<string, string>>;
  readonly status: number;
  readonly url: string;
}

export interface PluginWebViewPage {
  navigate(url: string, options?: PluginWebViewCallOptions): Promise<void>;
  executeJavaScript<T extends PluginJsonValue = PluginJsonValue>(
    code: string,
    options?: PluginWebViewCallOptions,
  ): Promise<T>;
  /** Sends one raw CDP command; platform support is documented by Runtime. */
  cdp<T extends PluginJsonValue = PluginJsonValue>(
    method: string,
    params?: PluginJsonObject,
    options?: PluginWebViewCallOptions,
  ): Promise<T>;
  /** Rendered HTML is bounded to 10 MiB of UTF-8 by the host. */
  getHtml(options?: PluginWebViewCallOptions): Promise<string>;
  /** Browser-session response bodies are bounded to 10 MiB of UTF-8. */
  fetch(request: PluginWebViewFetchRequest): Promise<PluginWebViewFetchResponse>;
  /** Browser input at CSS viewport coordinates, without DOM event synthesis. */
  click(request: { readonly x: number; readonly y: number; readonly timeoutMs?: number }): Promise<void>;
  /** Commit text to the currently focused editor. Does not select a field or submit. */
  inputText(text: string, options?: PluginWebViewCallOptions): Promise<void>;
  key(request: {
    readonly key: PluginWebViewKey;
    readonly modifiers?: readonly ("alt" | "control" | "shift")[];
    readonly timeoutMs?: number;
  }): Promise<void>;
  waitForText(request: {
    readonly text: string;
    readonly scope?: "text" | "html";
    readonly timeoutMs: number;
  }): Promise<{ readonly url: string }>;
  /** Wait for a DOM match in the current document. No implicit navigation. */
  waitForSelector(selector: string, options?: PluginWebViewCallOptions): Promise<{ readonly url: string }>;
  getUrl(options?: PluginWebViewCallOptions): Promise<string>;
  show(options?: PluginWebViewCallOptions): Promise<void>;
  hide(options?: PluginWebViewCallOptions): Promise<void>;
  close(options?: PluginWebViewCallOptions): Promise<void>;
}

export interface PluginWebViewApi {
  open(options?: PluginWebViewOpenOptions): Promise<PluginWebViewPage>;
  /** Exclusive from open through callback completion. Do not nest or retain the scoped page. */
  withPage<T>(action: (page: PluginWebViewPage) => T | PromiseLike<T>): Promise<T>;
  withPage<T>(options: PluginWebViewTaskOptions, action: (page: PluginWebViewPage) => T | PromiseLike<T>): Promise<T>;
}

export interface PluginBrowserHttpSession {
  /** Host-owned HTTPS session. Never navigates the page or exposes credentials. */
  fetch(request: {
    readonly url: string;
    readonly method?: "GET" | "POST";
    readonly headers?: Readonly<Record<string, string>>;
    readonly body?: string | null;
    readonly timeoutMs?: number;
    readonly maxResponseBytes?: number;
  }): Promise<{
    readonly status: number;
    readonly finalUrl: string;
    readonly headers: Readonly<Record<string, string>>;
    readonly body: string;
  }>;
}

export interface PluginBrowserSessionV1 {
  request(request: unknown): Promise<unknown>;
  requestCoordinates(request: unknown): Promise<unknown>;
  nativeInput(request: unknown): Promise<unknown>;
  controlClick(request: unknown): Promise<unknown>;
}

/** Stable failures that a source may intentionally surface to the host. */
export type PluginPublicErrorCode =
  | "interaction_required"
  | "source_access_blocked"
  | "source_media_resolution_failed";

/** Safe source-authored text shown with a stable public error code. */
export interface PluginPublicError {
  readonly annotation?: string;
  readonly code: PluginPublicErrorCode;
  readonly message: string;
}

/**
 * A bounded routing preference for one source-owned HTTP request.
 *
 * `direct` bypasses both the operating-system proxy and the Runtime's
 * configured source HTTP proxy. It never accepts a source-supplied proxy URL.
 */
export interface PluginHttpRequestInit extends RequestInit {
  /** Suppress HTTP debug output for session-bound requests, including response previews. */
  readonly sensitive?: boolean;
  readonly proxyMode?: "direct";
}

/** Runtime-owned resource transforms that never expose upstream bytes to plugins. */
export type PluginResourceTransform =
  | "sniff-image-content-type-v1"
  | "aes-cbc-prefixed-iv-image-v1"
  | "aes-cbc-encrypt-then-split-image-v1"
  | "aes-cbc-split-image-v1";

/**
 * A Runtime resource-proxy descriptor. `proxyMode` applies when Runtime
 * retrieves the upstream media bytes, including HLS playlists and segments.
 */
export type PluginHlsAdFilter = {
  /** Opt-in structural VOD analysis; no directory, domain or ad marker blacklist.
   * Runtime requires a short foreign sequence enclosed by the dominant content
   * family, consecutive original filenames when numbered, and bounded MPEG-TS
   * timestamp probes proving that the original stream resumes without the island.
   * Unsupported, encrypted, live and ambiguous manifests remain unchanged.
   */
  readonly algorithm: "sequence-islands-v1";
  readonly maximumInterstitialSeconds: number;
  readonly maximumInterstitialSegments: number;
  readonly minimumContentSegments: number;
  readonly minimumContentDurationRatio: number;
  /** Required separation from the content's 95th-percentile feature distance. */
  readonly minimumFeatureContrast: number;
};

export type PluginResourceProxyRequest = PluginJsonObject & {
  readonly proxyMode?: "direct";
  readonly resourceTransform?: PluginResourceTransform;
  /** Inherited by child HLS playlists only; media bytes remain Runtime-owned. */
  readonly hlsAdFilter?: PluginHlsAdFilter;
  /** Optional source-owned image handler invoked when the loopback URL is read. */
  readonly handler?: string;
  readonly params?: PluginJsonObject;
};

/** A decoded image returned by an optional source getResource export. */
export interface PluginImageResourceResponse {
  readonly bytes: Uint8Array;
  readonly mimeType: "image/jpeg" | "image/png" | "image/webp" | "image/gif";
}

/** Optional source module export for source-specific image decoding or assembly. */
export type PluginImageResourceHandler = (request: PluginResourceProxyRequest) => Promise<PluginImageResourceResponse> | PluginImageResourceResponse;

/** Optional website-account extension. The host owns the visible login page,
 * session and GET endpoints. Plugins only receive validated response text. */
export interface PluginWebsiteAccount {
  readonly version: 1;
  readonly loginUrl: string;
  readonly reads: readonly { readonly id: string; readonly method: "GET"; readonly url: string }[];
}
/** The source owns its session. getState supplies the form action for the current status.
 * No host website read permission or login URL is granted in this mode. */
export interface PluginFormAccount {
  readonly version: 1;
  readonly mode: "form";
}
export type PluginBottomItem = {
  readonly id: string;
  readonly label: string;
  readonly icon: "books" | "star" | "history";
  readonly insertBefore: "discover" | "profile";
  readonly visibleWhen: "active" | "signedIn";
  readonly page: { readonly kind: "account"; readonly target: string };
}
export interface PluginAccountSession {
  fetch(request: { readonly id: string }): Promise<{ readonly status: number; readonly body: string }>;
}
/** Ordered shortcuts on the signed-in profile. A matching bottom tab is optional.
 * The host opens getPage(target) and owns the route, layout and selected tab. */
export type PluginAccountEntry = {
  readonly id: string;
  readonly label: string;
  readonly target: string;
  readonly icon?: "books" | "star" | "history" | "audio" | "book" | "video";
  readonly count?: number | null;
};

/** Details appear in the account menu. Use a verified badge, or null. */
export type PluginAccountProfile = {
  readonly type: "profileCard";
  readonly id: string;
  readonly name: string;
  readonly avatarUrl: string | null;
  readonly subtitle: string | null;
  readonly badge: string | null;
  readonly details: readonly { readonly label: string; readonly value: string }[];
};

export interface PluginAccountModule {
  /** Opt in from getState only for a signed-in form account. The host stops
   * the current task on loss of foreground, source change or disposal. */
  onForeground?(request: { readonly signal: AbortSignal }): Promise<void>;
  getState(): Promise<{
    readonly status: "signedIn" | "signedOut" | "unknown";
    readonly foregroundIntervalSeconds?: number;
    /** A PluginAccountProfile and, for form accounts, one current formDialog.
     * Older sources may still supply a categoryCollection instead of entries. */
    readonly components: readonly PluginJsonObject[];
    /** An explicit empty list suppresses the legacy bottom-tab fallback. */
    readonly entries?: readonly PluginAccountEntry[];
  }>;
  getPage(request: {
    readonly target: string | null;
    readonly collectionId: string | null;
    readonly cursor: string | null;
    readonly pageSize: number;
  }): Promise<PluginJsonObject>;
}

/** A discovery button. Values are transient and never used as discovery targets. */
export type PluginDiscoveryFormDialogComponent = {
  readonly type: "formDialog";
  /** Zero-field actions only. A toggle shows the current value. Activation
   * still asks for confirmation unless direct is explicitly true. */
  readonly toggleValue?: boolean;
  readonly direct?: true;
  readonly id: string;
  readonly label: string;
  readonly title: string;
  readonly description: string | null;
  /** Zero fields displays a confirmation. A request button sends only the first field. */
  readonly fields: readonly {
    readonly id: string;
    readonly label: string;
    readonly kind: "phone" | "code" | "text" | "password";
    readonly maxLength: number;
  }[];
  readonly requestLabel: string | null;
  readonly submitLabel: string;
};

export type PluginDialogSubmission = {
  readonly id: string;
  readonly action: "request" | "submit" | "cancel";
  readonly values: Readonly<Record<string, string>>;
};

/** Return alongside an empty discovery document in response to a submission. */
export type PluginDialogReply = {
  /** Only on done. Stop the previous account's playback for this source. */
  readonly accountChanged?: true;
  readonly state: "stay" | "done" | "error";
  readonly message: string;
  readonly retryAfterSeconds: number;
};

export interface PluginDialogApi {
  /** Host supports cancellable foreground tasks for form accounts. */
  readonly accountForeground?: true;
  /** Single password field, submit only. Earlier hosts support 1024. */
  readonly maxPasswordLength?: number;
  /** Only during a user form action. Page calls window.mgreadDialog.complete(object),
   * cancel() or fail(). Cancellation returns null. No browser session is exported. */
  openWebView(options: { readonly html: string; readonly title: string; readonly timeoutMs?: number }): Promise<PluginJsonObject | null>;
}

export interface MgReadPluginContext {
  readonly dialog?: PluginDialogApi;
  readonly account?: { readonly session: PluginAccountSession };
  readonly app: {
    readonly nodeVersion: string;
    readonly pluginApi: number;
    readonly runtimeVersion: string;
  };
  readonly cacheDir: string;
  readonly dataDir: string;
  readonly errors: {
    raise(error: PluginPublicError): never;
    raise(code: PluginPublicErrorCode): never;
  };
  readonly http: {
    fetch(input: string | URL, init?: PluginHttpRequestInit): Promise<Response>;
  };
  readonly browser: {
    readonly session: PluginBrowserHttpSession;
    readonly sessionV1: PluginBrowserSessionV1;
  };
  readonly webview: PluginWebViewApi;
  readonly resource: {
    proxy(request: PluginResourceProxyRequest): string;
    proxy(request: PluginJsonObject): string;
  };
  readonly log: {
    debug(event: string): void;
    error(event: string): void;
    info(event: string): void;
    warn(event: string): void;
  };
  readonly plugin: {
    readonly id: string;
    readonly version: string;
  };
}
