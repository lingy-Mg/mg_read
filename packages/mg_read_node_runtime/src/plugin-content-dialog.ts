/** Form actions use a separate discover payload so no secrets become navigation keys. */
import type { PluginDialogReply, PluginDialogSubmission, PluginDiscoveryFormDialogComponent } from "@mgread/source-api";
import { MAX_ID_CHARACTERS, MAX_LABEL_CHARACTERS } from "./plugin-content-types.js";
import { assertUnique, fail, readArray, readEnum, readNullableCount, readNullableString, readRecord, readRequiredString } from "./plugin-content-validation.js";

const fieldId = /^[A-Za-z][A-Za-z0-9_-]{0,63}$/u;
const fieldKinds = new Set(["phone", "code", "text", "password"] as const);
const replyStates = new Set(["stay", "done", "error"] as const);

export function parseDialog(value: unknown, invalid: () => never): PluginDialogSubmission {
  if (!value || typeof value !== "object" || Array.isArray(value)) invalid();
  const { id, action, values } = value as Record<string, unknown>;
  if (Object.keys(value).length !== 3 || typeof id !== "string" || !id.trim() || id.length > MAX_ID_CHARACTERS ||
      (action !== "request" && action !== "submit" && action !== "cancel") ||
      !values || typeof values !== "object" || Array.isArray(values)) invalid();
  const entries = Object.entries(values);
  if (entries.length > 8 || (action === "cancel" && entries.length) || (action === "request" && entries.length !== 1)) invalid();
  for (const [key, input] of entries) {
    const max = action === "submit" && entries.length === 1 ? 16384 : 1024;
    if (!fieldId.test(key) || typeof input !== "string" || input.length > max) invalid();
  }
  return Object.freeze({ id, action, values: Object.freeze(Object.fromEntries(entries)) });
}

export function validateFormDialog(raw: Record<string, unknown>, id: string): PluginDiscoveryFormDialogComponent {
  const fields = Object.freeze(readArray(raw, "fields", 8).map(value => {
    const field = readRecord(value);
    const key = readRequiredString(field, "id", 64);
    const maxLength = readNullableCount(field, "maxLength");
    if (!fieldId.test(key) || !maxLength || maxLength > 16384) fail("Invalid dialog field.");
    return Object.freeze({
      id: key, maxLength, kind: readEnum(field, "kind", fieldKinds),
      label: readRequiredString(field, "label", MAX_LABEL_CHARACTERS),
    });
  }));
  assertUnique(fields.map(field => field.id));
  const requestLabel = readNullableString(raw, "requestLabel", MAX_LABEL_CHARACTERS);
  if (fields.some(f => f.maxLength > 1024 && (f.kind !== "password" || fields.length !== 1 || requestLabel !== null))) fail("Invalid password form.");
  if (requestLabel !== null && !fields.length) fail("A request button requires a field.");
  const { toggleValue, direct } = raw;
  if ((toggleValue !== undefined && (typeof toggleValue !== "boolean" || fields.length)) ||
      (direct !== undefined && (direct !== true || fields.length))) fail("Invalid zero-field action.");
  return Object.freeze({
    type: "formDialog", id, fields, requestLabel,
    ...(typeof toggleValue === "boolean" ? { toggleValue } : {}),
    ...(direct === true ? { direct: true as const } : {}),
    title: readRequiredString(raw, "title", MAX_LABEL_CHARACTERS),
    label: readRequiredString(raw, "label", MAX_LABEL_CHARACTERS),
    description: readNullableString(raw, "description", 512),
    submitLabel: readRequiredString(raw, "submitLabel", MAX_LABEL_CHARACTERS),
  });
}

export function validateDialogReply(value: unknown): PluginDialogReply {
  const raw = readRecord(value);
  const retryAfterSeconds = readNullableCount(raw, "retryAfterSeconds");
  if (retryAfterSeconds === null || retryAfterSeconds > 3600) fail("Invalid dialog retry interval.");
  if (raw.accountChanged !== undefined && (raw.accountChanged !== true || raw.state !== "done")) fail("Invalid account change.");
  return Object.freeze({
    ...(raw.accountChanged === true ? {accountChanged:true as const} : {}),
    state: readEnum(raw, "state", replyStates), retryAfterSeconds,
    message: readRequiredString(raw, "message", 512),
  });
}
