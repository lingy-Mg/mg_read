/**
 * 标准插件项目元数据校验。
 *
 * 职责：解析 package.json.mgread v1。发布 artifact 已在构建期内联外部依赖，
 * Runtime 安装契约只包含自包含的插件文件与 descriptor。
 * sourceUrl 是可缺省的展示元数据；缺省不影响安装或执行，显式提供时仍校验 URL。
 */
import type { PluginSourceState, PluginWebsiteAccount, PluginFormAccount, PluginBottomItem } from "@mgread/source-api";
import { access, lstat, readFile } from "node:fs/promises";
import { isAbsolute, resolve, sep } from "node:path";
import { MAX_PLUGIN_ICON_BYTES, type PluginIconMediaType } from "./plugin-single-file-layout.js";

/** MgRead metadata schema supported by this Runtime release. */
export const pluginPackageSchemaVersion = 1;

/** MgRead plugin API major supported by this Runtime release. */
export const pluginApiVersion = 1;

/** Content kinds accepted in package.json.mgread v1. */
export type PluginContentKind = "audio" | "manga" | "novel" | "video";
export type PluginPackageMode = "archive" | "single-file";

/** Stable failure raised while validating a standard Node plugin project. */
export class PluginPackageError extends Error {
  constructor(
    readonly code:
      | "plugin_entry_missing"
      | "plugin_package_invalid"
      | "plugin_package_legacy_unsupported",
  ) {
    super("The MgRead plugin package is invalid or unsupported.");
    this.name = "PluginPackageError";
  }
}

/** Validated public metadata read only from package.json. */
export interface PluginPackageDescriptor {
  readonly account?: PluginWebsiteAccount | PluginFormAccount;
  readonly navigation?: { readonly bottom: readonly PluginBottomItem[] };
  readonly contentKinds: readonly PluginContentKind[];
  readonly description?: string;
  /** Optional source-owned adult-content marker surfaced to the host UI. */
  readonly r18?: boolean;
  /** Source-owned availability, independent of the installation enable switch. */
  readonly sourceState?: PluginSourceState;
  readonly sourceStateReason?: string;
  readonly displayName: string;
  readonly entry: string;
  readonly id: string;
  readonly icon?: string;
  readonly name: string;
  readonly packageMode: PluginPackageMode;
  readonly pluginApi: typeof pluginApiVersion;
  readonly projectRoot: string;
  readonly sourceUrl?: string;
  readonly version: string;
}

/** Reads and validates package metadata for a standard plugin project. */
export interface ValidatedPluginProject {
  readonly descriptor: PluginPackageDescriptor;
  readonly packageJson: Readonly<Record<string, unknown>>;
}

export async function readPluginProject(
  projectRoot: string,
): Promise<ValidatedPluginProject> {
  const normalizedRoot = resolve(projectRoot);
  const packagePath = resolve(normalizedRoot, "package.json");
  try {
    await access(packagePath);
  } catch {
    try {
      await access(resolve(normalizedRoot, "manifest.json"));
      throw new PluginPackageError("plugin_package_legacy_unsupported");
    } catch (error) {
      if (error instanceof PluginPackageError) {
        throw error;
      }
      throw new PluginPackageError("plugin_package_invalid");
    }
  }

  const packageJson = await readJsonObject(
    packagePath,
    "plugin_package_invalid",
  );
  const descriptor = parsePluginPackageDescriptor(packageJson, normalizedRoot);
  try {
    await access(resolve(normalizedRoot, ...descriptor.entry.split("/")));
  } catch {
    throw new PluginPackageError("plugin_entry_missing");
  }
  if (descriptor.icon !== undefined) {
    try {
      await checkPluginIconFile(resolveInside(normalizedRoot, descriptor.icon));
    } catch {
      throw new PluginPackageError("plugin_package_invalid");
    }
  }

  return Object.freeze({
    descriptor,
    packageJson: Object.freeze(packageJson),
  });
}

/** Validates one plugin relative path and returns normalized `/` form. */
export function normalizePluginRelativePath(value: string): string {
  if (
    value.length === 0 ||
    value.includes("\\") ||
    value.includes("\0") ||
    value.startsWith("/") ||
    /^[A-Za-z]:/.test(value) ||
    isAbsolute(value)
  ) {
    throw new PluginPackageError("plugin_package_invalid");
  }
  const parts = value.split("/");
  if (parts.some((part) => part.length === 0 || part === "." || part === "..")) {
    throw new PluginPackageError("plugin_package_invalid");
  }
  return parts.join("/");
}

/** Resolves a previously validated relative path and proves containment. */
export function resolveInside(root: string, relativePath: string): string {
  const normalized = normalizePluginRelativePath(relativePath);
  const absolute = resolve(root, ...normalized.split("/"));
  const prefix = `${resolve(root)}${sep}`;
  if (!absolute.startsWith(prefix)) {
    throw new PluginPackageError("plugin_package_invalid");
  }
  return absolute;
}

async function readJsonObject(
  path: string,
  code: PluginPackageError["code"],
): Promise<Record<string, unknown>> {
  try {
    const value = JSON.parse(await readFile(path, "utf8")) as unknown;
    if (!isRecord(value)) {
      throw new Error("JSON root must be an object.");
    }
    return value;
  } catch (error) {
    if (error instanceof PluginPackageError) {
      throw error;
    }
    throw new PluginPackageError(code);
  }
}

export function parsePluginPackageDescriptor(
  packageJson: Record<string, unknown>,
  projectRoot: string,
): PluginPackageDescriptor {
  const name = packageJson.name;
  const version = packageJson.version;
  const entry = packageJson.main;
  const mgread = packageJson.mgread;
  if (
    typeof name !== "string" ||
    !isNpmPackageName(name) ||
    typeof version !== "string" ||
    !isExactSemver(version) ||
    typeof entry !== "string" ||
    packageJson.type !== "module" ||
    !isRecord(mgread)
  ) {
    throw new PluginPackageError("plugin_package_invalid");
  }
  const id = mgread.id;
  const displayName = mgread.displayName;
  const description = mgread.description;
  const sourceUrl = normalizePluginSourceUrl(mgread.sourceUrl);
  const schemaVersion = mgread.schemaVersion;
  const api = mgread.pluginApi;
  const contentKinds = mgread.contentKinds;
  const r18 = mgread.r18;
  const sourceState = mgread.sourceState;
  const sourceStateReason = mgread.sourceStateReason;
  const packageMode = mgread.packageMode ?? "single-file";
  const icon = mgread.icon;
  if (
    schemaVersion !== pluginPackageSchemaVersion ||
    api !== pluginApiVersion ||
    typeof id !== "string" ||
    !/^[a-z0-9]+(?:[.-][a-z0-9]+)+$/.test(id) ||
    typeof displayName !== "string" ||
    displayName.trim().length === 0 ||
    displayName.length > 128 ||
    (sourceUrl === undefined && mgread.sourceUrl !== undefined) ||
    (description !== undefined &&
      (typeof description !== "string" ||
        description.trim().length === 0 ||
        description.length > 240)) ||
    !Array.isArray(contentKinds) ||
    contentKinds.length === 0 ||
    contentKinds.some((kind) => kind !== "novel" && kind !== "manga" && kind !== "audio" && kind !== "video") ||
    new Set(contentKinds).size !== contentKinds.length ||
    (packageMode !== "single-file" && packageMode !== "archive") ||
    (r18 !== undefined && typeof r18 !== "boolean") ||
    (sourceState !== undefined && !["available", "disabled", "invalid"].includes(sourceState as string)) ||
    (sourceStateReason !== undefined && (typeof sourceStateReason !== "string" || sourceStateReason.trim().length === 0 || sourceStateReason.length > 240)) ||
    (icon !== undefined && !isSupportedIconPath(icon))
  ) {
    throw new PluginPackageError("plugin_package_invalid");
  }

  const normalizedEntry = normalizePluginRelativePath(entry);
  if (
    !normalizedEntry.startsWith("dist/") ||
    !/\.(?:cjs|js|mjs)$/.test(normalizedEntry)
  ) {
    throw new PluginPackageError("plugin_package_invalid");
  }
  return Object.freeze({
    ...parseSourceExtensions(mgread, sourceUrl),
    contentKinds: Object.freeze([...contentKinds] as PluginContentKind[]),
    ...(description === undefined ? {} : { description }),
    displayName,
    entry: normalizedEntry,
    id,
    ...(icon === undefined ? {} : { icon }),
    name,
    packageMode,
    pluginApi: pluginApiVersion,
    projectRoot,
    ...(sourceUrl === undefined ? {} : { sourceUrl }),
    ...(r18 === undefined ? {} : { r18 }),
    ...(sourceState === undefined ? {} : { sourceState: sourceState as PluginSourceState }),
    ...(sourceStateReason === undefined ? {} : { sourceStateReason: sourceStateReason as string }),
    version,
  });
}

export function normalizePluginSourceUrl(value: unknown): string | undefined {
  if (typeof value !== "string" || value.trim() === "") return undefined;
  try {
    const url = new URL(value.trim());
    if ((url.protocol !== "http:" && url.protocol !== "https:") || url.hostname === "" ||
        url.username !== "" || url.password !== "" || url.search !== "" || url.hash !== "" ||
        url.hostname === "localhost" || url.hostname.endsWith(".localhost") || url.hostname.endsWith(".local")) return undefined;
    url.pathname = url.pathname === "/" ? "/" : url.pathname.replace(/\/+$/u, "");
    return url.toString();
  } catch {
    return undefined;
  }
}

/** A token may outlive the file it originally described. Recheck on every read. */
export async function checkPluginIconFile(path: string): Promise<void> {
  const file = await lstat(path);
  if (!file.isFile() || file.isSymbolicLink() || file.size <= 0 || file.size > MAX_PLUGIN_ICON_BYTES) {
    throw new PluginPackageError("plugin_package_invalid");
  }
}

export function pluginIconMediaType(path: string): PluginIconMediaType | undefined {
  const lower = path.toLowerCase();
  if (lower.endsWith(".png")) return "image/png";
  if (lower.endsWith(".jpg") || lower.endsWith(".jpeg")) return "image/jpeg";
  return lower.endsWith(".webp") ? "image/webp" : undefined;
}

function isSupportedIconPath(value: unknown): value is string {
  if (typeof value !== "string") return false;
  try {
    const normalized = normalizePluginRelativePath(value);
    return normalized.startsWith("assets/") && pluginIconMediaType(normalized) !== undefined;
  } catch {
    return false;
  }
}

function isExactSemver(value: string): boolean {
  return /^(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/.test(value);
}

function isNpmPackageName(value: string): boolean {
  return /^(?:@[a-z0-9][a-z0-9._-]*\/[a-z0-9][a-z0-9._-]*|[a-z0-9][a-z0-9._-]*)$/.test(value);
}

/** Website accounts grant fixed GETs. Form accounts grant no browser permissions. */
function parseSourceExtensions(raw: Record<string, unknown>, sourceUrl?: string):
    Pick<PluginPackageDescriptor, "account" | "navigation"> {
  if (raw.account === undefined && raw.navigation === undefined) return {};
  const invalid = (): never => { throw new PluginPackageError("plugin_package_invalid"); };
  const bounded = (v: unknown, max: number): v is string =>
    typeof v === "string" && v.trim() === v && v.length > 0 && v.length <= max && !/[\u0000-\u001f]/u.test(v);
  function website(value: unknown): string {
    if (!bounded(value, 2048) || !sourceUrl || !URL.canParse(value)) return invalid();
    const url = new URL(value);
    if (url.protocol !== "https:" || url.username || url.password || url.hash ||
        url.origin !== new URL(sourceUrl).origin) return invalid();
    return url.href;
  }
  const account = raw.account;
  if (!isRecord(account) || account.version !== 1) return invalid();
  const names = new Set<string>();
  let config: PluginFormAccount | PluginWebsiteAccount;
  if (account.mode === "form") {
    if (Object.keys(account).some(key => key !== "version" && key !== "mode")) return invalid();
    config = Object.freeze({ version: 1, mode: "form" });
  } else {
    if (account.mode !== undefined || !Array.isArray(account.reads) ||
        !account.reads.length || account.reads.length > 16) return invalid();
    const reads = account.reads.map((entry: unknown) => {
      if (!isRecord(entry) || !bounded(entry.id, 64) || names.has(entry.id) || entry.method !== "GET") return invalid();
      names.add(entry.id);
      return Object.freeze({ id: entry.id, method: "GET" as const, url: website(entry.url) });
    });
    const loginUrl = website(account.loginUrl);
    if (new URL(loginUrl).search) return invalid();
    config = Object.freeze({ version: 1, loginUrl, reads: Object.freeze(reads) });
  }
  if (raw.navigation === undefined) return { account: config };
  if (!isRecord(raw.navigation) || !Array.isArray(raw.navigation.bottom) || raw.navigation.bottom.length > 2) return invalid();
  names.clear();
  const bottom = raw.navigation.bottom.map((item: unknown): PluginBottomItem => {
    if (!isRecord(item) || !bounded(item.id, 48) || !/^[a-z0-9_-]+$/u.test(item.id) || names.has(item.id) ||
        !bounded(item.label, 8) || !isRecord(item.page) || item.page.kind !== "account" || !bounded(item.page.target, 128) ||
        (item.icon !== "books" && item.icon !== "star" && item.icon !== "history") ||
        (item.insertBefore !== "profile" && item.insertBefore !== "discover") ||
        (item.visibleWhen !== "active" && item.visibleWhen !== "signedIn")) return invalid();
    names.add(item.id);
    return Object.freeze({ id: item.id, label: item.label, icon: item.icon, insertBefore: item.insertBefore,
      visibleWhen: item.visibleWhen, page: Object.freeze({ kind: "account" as const, target: item.page.target }) });
  });
  return { account: config, navigation: Object.freeze({ bottom: Object.freeze(bottom) }) };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
