/** Published v2 layout shared by the Runtime and the source packaging tool. */
import { createHash } from "node:crypto";

export const PLUGIN_SINGLE_FILE_PREFIX = "/* @mgread-plugin-v2\n";
export const MAX_PLUGIN_SINGLE_FILE_HEADER_BYTES = 512 * 1024;
export const MAX_PLUGIN_ICON_BYTES = 256 * 1024;

const headerEnd = "\n*/\n\n";
const iconStart = "\n\n/* @mgread-plugin-icon\n";
const iconEnd = "\n*/\n";
const iconLineLength = 96;
const maxIconBase64Length = Math.ceil(MAX_PLUGIN_ICON_BYTES / 3) * 4;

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

function formatIconBlock(data: string): string {
  const lines: string[] = [];
  for (let offset = 0; offset < data.length; offset += iconLineLength) {
    lines.push(data.slice(offset, offset + iconLineLength));
  }
  return iconStart + lines.join("\n") + iconEnd;
}
