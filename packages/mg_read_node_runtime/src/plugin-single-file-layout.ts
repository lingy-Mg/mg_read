/** Single-file layouts shared by the Runtime, packer, and source testkit. */
import { createHash } from "node:crypto";

export const PLUGIN_SINGLE_FILE_PREFIX = "/* @mgread-plugin-v2\n";
export const PLUGIN_SOURCE_FILE_MARKER = "/* @mgread-source-v1";
export const MAX_PLUGIN_SINGLE_FILE_HEADER_BYTES = 512 * 1024;
export const MAX_PLUGIN_ICON_BYTES = 256 * 1024;

const headerEnd = "\n*/\n\n";
const iconStart = "\n\n/* @mgread-plugin-icon\n";
const iconEnd = "\n*/\n";
const iconLineLength = 96;
const maxIconBase64Length = Math.ceil(MAX_PLUGIN_ICON_BYTES / 3) * 4;
const sourceIconMarker = "\n/* @mgread-source-icon";

export type PluginIconMediaType = "image/jpeg" | "image/png" | "image/webp";

interface EncodedIcon {
  readonly bytes: number;
  readonly data: string;
  readonly mediaType: string;
  readonly sha256: string;
}

export class PluginSingleFileError extends Error {
  readonly code: "plugin_artifact_invalid" | "plugin_artifact_limit_exceeded";

  constructor(code: PluginSingleFileError["code"]) {
    super("The MgRead single-file plugin artifact is invalid or unsupported.");
    this.name = "PluginSingleFileError";
    this.code = code;
  }
}

export function encodePluginSingleFileV2(code: Buffer, descriptor: { readonly main: string }, icon?: EncodedIcon): Buffer {
  // Only the installer needs the internal entry path after it extracts the code.
  const { main: _entry, ...publishedDescriptor } = descriptor;
  const header = {
    formatVersion: 2,
    descriptor: publishedDescriptor,
    codeBytes: code.byteLength,
    codeSha256: createHash("sha256").update(code).digest("hex"),
    ...(icon === undefined ? {} : { icon: { mediaType: icon.mediaType, bytes: icon.bytes, sha256: icon.sha256 } }),
  };
  // Escape a comment terminator in metadata without changing the decoded JSON value.
  const json = JSON.stringify(header, null, 2).replaceAll("*/", "*\\/");
  const prefix = Buffer.from(PLUGIN_SINGLE_FILE_PREFIX + json + headerEnd);
  if (prefix.byteLength > MAX_PLUGIN_SINGLE_FILE_HEADER_BYTES) {
    throw new PluginSingleFileError("plugin_artifact_limit_exceeded");
  }
  return Buffer.concat(icon === undefined ? [prefix, code] : [prefix, code, Buffer.from(formatIconBlock(icon.data))]);
}

export function splitPluginSingleFileV2(artifact: Buffer): {
  readonly header: Record<string, unknown>;
  readonly code: Buffer;
  readonly iconData?: string;
} {
  if (!artifact.subarray(0, PLUGIN_SINGLE_FILE_PREFIX.length).equals(Buffer.from(PLUGIN_SINGLE_FILE_PREFIX))) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const headerLimit = artifact.subarray(0, MAX_PLUGIN_SINGLE_FILE_HEADER_BYTES);
  const end = headerLimit.indexOf(headerEnd, PLUGIN_SINGLE_FILE_PREFIX.length);
  if (end < 0) {
    throw new PluginSingleFileError(artifact.byteLength >= MAX_PLUGIN_SINGLE_FILE_HEADER_BYTES
      ? "plugin_artifact_limit_exceeded" : "plugin_artifact_invalid");
  }
  const codeStart = end + headerEnd.length;
  let raw: unknown;
  try {
    const json = new TextDecoder("utf-8", { fatal: true }).decode(artifact.subarray(PLUGIN_SINGLE_FILE_PREFIX.length, end));
    if (json.includes("*/")) throw new Error("Invalid comment terminator");
    raw = JSON.parse(json) as unknown;
  } catch {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  if (raw === null || typeof raw !== "object" || Array.isArray(raw)) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const header = raw as Record<string, unknown>;
  if (header.formatVersion !== 2 ||
      typeof header.codeBytes !== "number" || !Number.isSafeInteger(header.codeBytes) ||
      header.codeBytes <= 0 || header.codeBytes > artifact.byteLength - codeStart) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const codeEnd = codeStart + header.codeBytes;
  const code = artifact.subarray(codeStart, codeEnd);
  if (!("icon" in header)) {
    if (codeEnd !== artifact.byteLength) throw new PluginSingleFileError("plugin_artifact_invalid");
    return { header, code };
  }
  const bytes = artifact.subarray(codeEnd);
  if (bytes.byteLength > iconStart.length + maxIconBase64Length + Math.ceil(maxIconBase64Length / iconLineLength) + iconEnd.length) {
    throw new PluginSingleFileError("plugin_artifact_limit_exceeded");
  }
  const block = bytes.toString("latin1");
  if (!block.startsWith(iconStart) || !block.endsWith(iconEnd)) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const iconData = block.slice(iconStart.length, -iconEnd.length).replaceAll("\n", "");
  if (!/^[A-Za-z0-9+/]+={0,2}$/u.test(iconData) || formatIconBlock(iconData) !== block) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  return { header, code, iconData };
}

/** Reads an editable artifact with no precomputed code or icon hashes. */
export function splitPluginSourceFile(artifact: Buffer) {
  const headerBytes = artifact.subarray(0, MAX_PLUGIN_SINGLE_FILE_HEADER_BYTES);
  const header = /^\/\* @mgread-source-v1\r?\n([\s\S]+?)\r?\n\*\/\r?\n/u.exec(headerBytes.toString("latin1"));
  if (header?.[1] === undefined) throw new PluginSingleFileError("plugin_artifact_invalid");
  const metadataStart = headerBytes.indexOf(10) + 1;
  const raw = readSourceMetadata(headerBytes.subarray(metadataStart, metadataStart + header[1].length));
  const { id, version, icon: iconMetadata, ...metadata } = raw;
  if (typeof id !== "string" || typeof version !== "string" || typeof metadata.sourceUrl !== "string" ||
      metadata.sourceUrl.length === 0 || metadata.pluginApi !== 1 || !Array.isArray(metadata.contentKinds) ||
      metadata.contentKinds.length === 0) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const footerStart = artifact.lastIndexOf(sourceIconMarker);
  const hasFooter = footerStart >= header[0].length;
  if ((iconMetadata !== undefined) !== hasFooter) throw new PluginSingleFileError("plugin_artifact_invalid");
  const icon = hasFooter ? readSourceIcon(artifact.subarray(footerStart), iconMetadata) : undefined;
  const code = artifact.subarray(header[0].length, hasFooter ? footerStart : artifact.byteLength);
  if (!code.some((byte) => byte !== 9 && byte !== 10 && byte !== 13 && byte !== 32)) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const packageJson = {
    name: id,
    version,
    type: "module",
    main: "dist/index.mjs",
    engines: { node: ">=24" },
    mgread: {
      ...metadata,
      id,
      schemaVersion: 1,
      packageMode: "single-file",
      ...(icon === undefined ? {} : { icon: icon.path }),
    },
  };
  return { packageJson, code, icon };
}

function readSourceMetadata(bytes: Buffer): Record<string, unknown> {
  try {
    const json = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
    const raw = JSON.parse(json) as unknown;
    const fields = ["id", "version", "displayName", "pluginApi", "sourceUrl", "contentKinds", "description",
      "r18", "icon", "sourceState", "sourceStateReason", "account", "navigation"];
    if (json.includes("*/") || raw === null || typeof raw !== "object" || Array.isArray(raw) ||
        Object.keys(raw).some((key) => !fields.includes(key))) throw new Error("Invalid source metadata");
    return raw as Record<string, unknown>;
  } catch {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
}

function readSourceIcon(footer: Buffer, metadata: unknown): { bytes: Buffer; mediaType: PluginIconMediaType; path: string } {
  if (metadata === null || typeof metadata !== "object" || !("encoding" in metadata) || metadata.encoding !== "base64" ||
      !("mediaType" in metadata) || Object.keys(metadata).length !== 2) {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  const mediaType = metadata.mediaType;
  if (mediaType !== "image/png" && mediaType !== "image/jpeg" && mediaType !== "image/webp") {
    throw new PluginSingleFileError("plugin_artifact_invalid");
  }
  // Each Base64 character can be followed by a CRLF in an editable source.
  if (footer.byteLength > sourceIconMarker.length + maxIconBase64Length * 3 + 10) {
    throw new PluginSingleFileError("plugin_artifact_limit_exceeded");
  }
  const match = /^\n\/\* @mgread-source-icon\r?\n([A-Za-z0-9+/=\r\n]+)\r?\n\*\/(?:\r?\n)?$/u.exec(footer.toString("latin1"));
  if (match?.[1] === undefined) throw new PluginSingleFileError("plugin_artifact_invalid");
  const data = match[1].replace(/[\r\n]/gu, "");
  const bytes = Buffer.from(data, "base64");
  if (bytes.byteLength > MAX_PLUGIN_ICON_BYTES) throw new PluginSingleFileError("plugin_artifact_limit_exceeded");
  if (bytes.toString("base64") !== data) throw new PluginSingleFileError("plugin_artifact_invalid");
  assertPluginIconSignature(bytes, mediaType);
  const extension = mediaType === "image/jpeg" ? "jpg" : mediaType.slice("image/".length);
  return { bytes, mediaType, path: `assets/icon.${extension}` };
}

export function assertPluginIconSignature(bytes: Buffer, mediaType: PluginIconMediaType): void {
  const valid = mediaType === "image/png"
    ? bytes.byteLength >= 8 && bytes.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))
    : mediaType === "image/jpeg"
      ? bytes.byteLength >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff
      : bytes.byteLength >= 12 && bytes.subarray(0, 4).toString("ascii") === "RIFF" &&
        bytes.subarray(8, 12).toString("ascii") === "WEBP";
  if (!valid) throw new PluginSingleFileError("plugin_artifact_invalid");
}

function formatIconBlock(data: string): string {
  const lines: string[] = [];
  for (let offset = 0; offset < data.length; offset += iconLineLength) {
    lines.push(data.slice(offset, offset + iconLineLength));
  }
  return iconStart + lines.join("\n") + iconEnd;
}
