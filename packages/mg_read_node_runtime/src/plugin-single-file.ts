/**
 * `.mgplugin.js` 单文件 artifact 编解码器。
 *
 * 职责：
 * - 生成可读的 v2 单文件 ESM artifact，安装时也接受既有 v1 和可直接编辑的来源文件。
 * - 校验 artifact 容器、图标、摘要与大小边界，但绝不分析或执行插件代码。
 * - 将已验证 artifact 合成为标准无依赖 Node 项目输入。
 *
 * 注意：
 * - 单文件代码的运行时依赖由实际 Node 启动处理，不在安装阶段静态扫描。
 * - v1 头保留原有的 canonical JSON 校验，v2 以 UTF-8 JSON 及独立图标注释承载元数据。
 *
 */
import { contentLimits } from './content-limits.js';
import { createHash } from "node:crypto";
import { mkdir, readFile, stat, writeFile } from "node:fs/promises";
import { dirname, extname, resolve } from "node:path";

import {
  type PluginContentKind,
  type PluginPackageDescriptor,
  parsePluginPackageDescriptor,
  pluginApiVersion,
  pluginPackageSchemaVersion,
  readPluginProject,
  resolveInside,
} from "./plugin-package.js";
import {
  assertPluginIconSignature,
  encodePluginSingleFileV2,
  MAX_PLUGIN_ICON_BYTES,
  MAX_PLUGIN_SINGLE_FILE_HEADER_BYTES,
  PLUGIN_SINGLE_FILE_PREFIX,
  PLUGIN_SOURCE_FILE_MARKER,
  PluginSingleFileError,
  splitPluginSingleFileV2,
  splitPluginSourceFile,
} from "./plugin-single-file-layout.js";
import { supportedPluginNodeRange } from "./runtime-version.js";

export const MAX_PLUGIN_ARTIFACT_BYTES = contentLimits.pluginArtifactBytes;
export { MAX_PLUGIN_ICON_BYTES, MAX_PLUGIN_SINGLE_FILE_HEADER_BYTES, PLUGIN_SINGLE_FILE_PREFIX, PluginSingleFileError };
const legacyPrefix = "// @mgread-plugin-v1 ";

export type PluginArtifactFormat = "archive" | "singleFile";

export interface SingleFilePluginDescriptor {
  readonly engines: { readonly node: string };
  readonly main: "dist/index.mjs";
  readonly mgread: {
    readonly contentKinds: readonly PluginContentKind[];
    readonly description?: string;
    readonly displayName: string;
    readonly icon?: string;
    readonly id: string;
    readonly packageMode: "single-file";
    readonly pluginApi: typeof pluginApiVersion;
    readonly r18?: boolean;
    readonly schemaVersion: typeof pluginPackageSchemaVersion;
    readonly sourceUrl?: string;
    readonly sourceState?: PluginPackageDescriptor["sourceState"];
    readonly sourceStateReason?: string;
    readonly account?: PluginPackageDescriptor["account"];
    readonly navigation?: PluginPackageDescriptor["navigation"];
  };
  readonly name: string;
  readonly type: "module";
  readonly version: string;
}

export interface SingleFilePluginIcon {
  readonly bytes: number;
  readonly data: string;
  readonly mediaType: "image/jpeg" | "image/png" | "image/webp";
  readonly sha256: string;
}

export interface SingleFilePluginEnvelope {
  readonly codeBytes: number;
  readonly codeSha256: string;
  readonly descriptor: SingleFilePluginDescriptor;
  readonly formatVersion: 1 | 2 | "source-v1";
  readonly icon?: SingleFilePluginIcon;
}

export interface ParsedSingleFilePlugin {
  readonly code: Buffer;
  readonly descriptor: SingleFilePluginDescriptor;
  readonly envelope: SingleFilePluginEnvelope;
  readonly icon?: { readonly bytes: Buffer; readonly mediaType: SingleFilePluginIcon["mediaType"] };
}

export interface PluginSingleFileCreateOptions {
  readonly versionOverride?: string;
}

/** Builds a deterministic `.mgplugin.js` from one standard development project. */
export async function createPluginSingleFile(
  projectRoot: string,
  targetFile: string,
  options: PluginSingleFileCreateOptions = {},
): Promise<void> {
  const project = await readPluginProject(projectRoot);
  if (project.descriptor.packageMode !== "single-file") {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const version = options.versionOverride ?? project.descriptor.version;
  if (!isExactSemver(version)) throw new PluginSingleFileError("plugin_artifact_invalid");
  const code = await readFile(resolveInside(projectRoot, project.descriptor.entry));
  const descriptor = descriptorForEnvelope(project.descriptor, version);
  const icon = project.descriptor.icon === undefined
    ? undefined
    : await readIcon(projectRoot, project.descriptor.icon);
  const artifact = encodePluginSingleFileV2(code, descriptor, icon);
  if (artifact.byteLength > MAX_PLUGIN_ARTIFACT_BYTES) {
    throw new PluginSingleFileError("plugin_artifact_limit_exceeded");
  }
  await mkdir(dirname(resolve(targetFile)), { recursive: true });
  await writeFile(targetFile, artifact, { flag: "wx", mode: 0o444 });
}

function parseSourceFile(artifact: Buffer): ParsedSingleFilePlugin {
  const { packageJson, code, icon } = splitPluginSourceFile(artifact);
  let project: PluginPackageDescriptor;
  try {
    project = parsePluginPackageDescriptor(packageJson, ".");
  } catch {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const standard = descriptorForEnvelope(project, project.version);
  const descriptor = project.r18 === undefined ? standard : Object.freeze({
    ...standard,
    mgread: Object.freeze({ ...standard.mgread, r18: project.r18 }),
  });
  const envelope: SingleFilePluginEnvelope = Object.freeze({
    formatVersion: "source-v1",
    descriptor,
    codeBytes: code.byteLength,
    codeSha256: sha256(code),
    ...(icon === undefined ? {} : { icon: Object.freeze({
      bytes: icon.bytes.byteLength,
      mediaType: icon.mediaType,
      data: icon.bytes.toString("base64"),
      sha256: sha256(icon.bytes),
    }) }),
  });
  return Object.freeze({ code: Buffer.from(code), descriptor, envelope,
    ...(icon === undefined ? {} : { icon: Object.freeze({ bytes: icon.bytes, mediaType: icon.mediaType }) }),
  });
}

/** Parses a `.mgplugin.js` and verifies declared hashes without executing it. */
export async function parsePluginSingleFile(artifactFile: string): Promise<ParsedSingleFilePlugin> {
  const metadata = await stat(artifactFile).catch(() => {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  });
  if (!metadata.isFile()) throw new PluginSingleFileError("plugin_artifact_invalid");
  if (metadata.size <= legacyPrefix.length || metadata.size > MAX_PLUGIN_ARTIFACT_BYTES) {
    throw new PluginSingleFileError("plugin_artifact_limit_exceeded");
  }
  const artifact = await readFile(artifactFile);
  if (artifact.byteLength > MAX_PLUGIN_ARTIFACT_BYTES) {
    throw new PluginSingleFileError("plugin_artifact_limit_exceeded");
  }
  if (artifact.toString("utf8", 0, PLUGIN_SOURCE_FILE_MARKER.length) === PLUGIN_SOURCE_FILE_MARKER) {
    return parseSourceFile(artifact);
  }
  const current = artifact.toString("utf8", 0, PLUGIN_SINGLE_FILE_PREFIX.length) === PLUGIN_SINGLE_FILE_PREFIX;
  const { header, code, iconData } = current ? splitPluginSingleFileV2(artifact) : splitLegacyPluginSingleFile(artifact);
  const envelope = parseEnvelope(header, current ? 2 : 1, iconData);
  if (code.byteLength !== envelope.codeBytes || sha256(code) !== envelope.codeSha256) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const icon = envelope.icon === undefined ? undefined : decodeIcon(envelope.icon);
  return Object.freeze({
    code: Buffer.from(code),
    descriptor: envelope.descriptor,
    envelope,
    ...(icon === undefined ? {} : { icon }),
  });
}

function splitLegacyPluginSingleFile(artifact: Buffer): {
  readonly header: unknown;
  readonly code: Buffer;
  readonly iconData?: never;
} {
  const newline = artifact.indexOf(0x0a);
  if (newline < 0 || newline + 1 > MAX_PLUGIN_SINGLE_FILE_HEADER_BYTES) {
    throw new PluginSingleFileError("plugin_artifact_limit_exceeded");
  }
  const header = artifact.subarray(0, newline + 1).toString("utf8");
  if (!header.startsWith(legacyPrefix) || header.endsWith("\r\n")) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const encoded = header.slice(legacyPrefix.length, -1);
  if (!/^[A-Za-z0-9_-]+$/.test(encoded)) throw new PluginSingleFileError("plugin_artifact_invalid");
  let raw: unknown;
  try {
    const jsonBytes = Buffer.from(encoded, "base64url");
    if (jsonBytes.toString("base64url") !== encoded) throw new Error("non-canonical base64url");
    raw = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(jsonBytes)) as unknown;
    if (canonicalJson(raw) !== jsonBytes.toString("utf8")) throw new Error("non-canonical JSON");
  } catch {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  return { header: raw, code: artifact.subarray(newline + 1) };
}

/** Writes a verified single-file artifact as the standard installed project tree. */
export async function materializePluginSingleFile(
  artifactFile: string,
  destinationRoot: string,
): Promise<ParsedSingleFilePlugin> {
  const parsed = await parsePluginSingleFile(artifactFile);
  const packageJson = packageJsonFor(parsed.descriptor);
  await mkdir(resolve(destinationRoot, "dist"), { recursive: true });
  await Promise.all([
    writeFile(resolve(destinationRoot, "package.json"), `${JSON.stringify(packageJson, null, 2)}\n`, { flag: "wx", mode: 0o444 }),
    writeFile(resolve(destinationRoot, "dist", "index.mjs"), parsed.code, { flag: "wx", mode: 0o444 }),
  ]);
  if (parsed.icon !== undefined && parsed.descriptor.mgread.icon !== undefined) {
    const target = resolveInside(destinationRoot, parsed.descriptor.mgread.icon);
    await mkdir(dirname(target), { recursive: true });
    await writeFile(target, parsed.icon.bytes, { flag: "wx", mode: 0o444 });
  }
  return parsed;
}

function descriptorForEnvelope(
  descriptor: PluginPackageDescriptor,
  version: string,
): SingleFilePluginDescriptor {
  return Object.freeze({
    engines: Object.freeze({ node: supportedPluginNodeRange }),
    main: "dist/index.mjs",
    mgread: Object.freeze({
      contentKinds: Object.freeze([...descriptor.contentKinds]),
      ...(descriptor.description === undefined ? {} : { description: descriptor.description }),
      displayName: descriptor.displayName,
      ...(descriptor.icon === undefined ? {} : { icon: descriptor.icon }),
      id: descriptor.id,
      packageMode: "single-file",
      pluginApi: descriptor.pluginApi,
      schemaVersion: pluginPackageSchemaVersion,
      ...(descriptor.account ? { account: descriptor.account, navigation: descriptor.navigation } : {}),
      ...(descriptor.sourceUrl === undefined ? {} : { sourceUrl: descriptor.sourceUrl }),
      ...(descriptor.sourceState === undefined ? {} : { sourceState: descriptor.sourceState }),
      ...(descriptor.sourceStateReason === undefined ? {} : { sourceStateReason: descriptor.sourceStateReason }),
    }),
    name: descriptor.name,
    type: "module",
    version,
  });
}

function parseEnvelope(value: unknown, formatVersion: 1 | 2, iconData?: string): SingleFilePluginEnvelope {
  if (!isRecord(value) || value.formatVersion !== formatVersion ||
      !isPositiveBoundedInteger(value.codeBytes, MAX_PLUGIN_ARTIFACT_BYTES) ||
      !isSha256(value.codeSha256) || !isRecord(value.descriptor)) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const descriptor = parseEnvelopeDescriptor(value.descriptor, formatVersion);
  const icon = value.icon === undefined ? undefined : parseIconEnvelope(value.icon, iconData);
  if ((descriptor.mgread.icon === undefined) !== (icon === undefined)) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  if (descriptor.mgread.icon !== undefined && icon !== undefined &&
      mediaTypeForIcon(descriptor.mgread.icon) !== icon.mediaType) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const allowed = new Set(["codeBytes", "codeSha256", "descriptor", "formatVersion", "icon"]);
  if (Object.keys(value).some((key) => !allowed.has(key))) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  return Object.freeze({
    codeBytes: value.codeBytes,
    codeSha256: value.codeSha256,
    descriptor,
    formatVersion,
    ...(icon === undefined ? {} : { icon }),
  });
}

function parseEnvelopeDescriptor(value: Record<string, unknown>, formatVersion: 1 | 2): SingleFilePluginDescriptor {
  const allowed = new Set(["engines", "main", "mgread", "name", "type", "version"]);
  const hasExpectedEntry = formatVersion === 1 ? value.main === "dist/index.mjs" : !Object.hasOwn(value, "main");
  if (Object.keys(value).some((key) => !allowed.has(key)) || value.type !== "module" ||
      !hasExpectedEntry || !isRecord(value.engines) ||
      Object.keys(value.engines).length !== 1 ||
      typeof value.engines.node !== "string" ||
      !isRecord(value.mgread)) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const mgreadAllowed = new Set([
    "contentKinds", "description", "displayName", "icon", "id",
    "packageMode", "pluginApi", "schemaVersion", "sourceUrl", "sourceState", "sourceStateReason", "account", "navigation",
  ]);
  if (Object.keys(value.mgread).some((key) => !mgreadAllowed.has(key)) ||
      value.mgread.packageMode !== "single-file" ||
      value.mgread.schemaVersion !== pluginPackageSchemaVersion ||
      value.mgread.pluginApi !== pluginApiVersion) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  let normalized: PluginPackageDescriptor;
  try {
    normalized = parsePluginPackageDescriptor({ ...value, main: "dist/index.mjs" }, ".");
  } catch {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  return descriptorForEnvelope(normalized, normalized.version);
}

function parseIconEnvelope(value: unknown, footer?: string): SingleFilePluginIcon {
  if (!isRecord(value) || Object.keys(value).length !== (footer === undefined ? 4 : 3) ||
      !isPositiveBoundedInteger(value.bytes, MAX_PLUGIN_ICON_BYTES) ||
      (value.mediaType !== "image/png" && value.mediaType !== "image/jpeg" && value.mediaType !== "image/webp") ||
      !isSha256(value.sha256)) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const data = footer ?? value.data;
  if (typeof data !== "string" || !/^[A-Za-z0-9+/]+={0,2}$/.test(data)) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  return Object.freeze({ bytes: value.bytes, data, mediaType: value.mediaType, sha256: value.sha256 });
}

function decodeIcon(icon: SingleFilePluginIcon): ParsedSingleFilePlugin["icon"] {
  const bytes = Buffer.from(icon.data, "base64");
  if (bytes.toString("base64") !== icon.data || bytes.byteLength !== icon.bytes || sha256(bytes) !== icon.sha256) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  assertPluginIconSignature(bytes, icon.mediaType);
  return Object.freeze({ bytes, mediaType: icon.mediaType });
}

async function readIcon(projectRoot: string, relativePath: string): Promise<SingleFilePluginIcon> {
  const bytes = await readFile(resolveInside(projectRoot, relativePath));
  if (bytes.byteLength === 0 || bytes.byteLength > MAX_PLUGIN_ICON_BYTES) {
    throw new PluginSingleFileError("plugin_artifact_limit_exceeded");
  }
  const mediaType = mediaTypeForIcon(relativePath);
  assertPluginIconSignature(bytes, mediaType);
  return Object.freeze({
    bytes: bytes.byteLength,
    data: bytes.toString("base64"),
    mediaType,
    sha256: sha256(bytes),
  });
}

function packageJsonFor(descriptor: SingleFilePluginDescriptor): Record<string, unknown> {
  return { ...descriptor };
}

function canonicalJson(value: unknown): string {
  if (value === null || typeof value === "boolean" || typeof value === "string") return JSON.stringify(value);
  if (typeof value === "number" && Number.isFinite(value)) return JSON.stringify(value);
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(",")}]`;
  if (isRecord(value)) {
    return `{${Object.keys(value).sort().map((key) => `${JSON.stringify(key)}:${canonicalJson(value[key])}`).join(",")}}`;
  }
  throw new PluginSingleFileError("plugin_artifact_invalid");
}

function mediaTypeForIcon(path: string): SingleFilePluginIcon["mediaType"] {
  switch (extname(path).toLowerCase()) {
    case ".png": return "image/png";
    case ".jpg":
    case ".jpeg": return "image/jpeg";
    case ".webp": return "image/webp";
    default: throw new PluginSingleFileError("plugin_artifact_invalid");
  }
}

function sha256(bytes: Uint8Array): string {
  return createHash("sha256").update(bytes).digest("hex");
}

function isPositiveBoundedInteger(value: unknown, maximum: number): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value > 0 && value <= maximum;
}

function isSha256(value: unknown): value is string {
  return typeof value === "string" && /^[a-f0-9]{64}$/.test(value);
}

function isExactSemver(value: string): boolean {
  return /^(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/.test(value);
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
