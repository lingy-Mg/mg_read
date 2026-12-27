/** Audio metering uses a private control payload, never a discovery target or resource URL. */
import type { PluginAudioUsageEvent, PluginAudioUsageOffer, PluginAudioUsageReply } from "@mgread/source-api";

export function usageKey(value: unknown): value is string {
  return typeof value === "string" && /^[A-Za-z0-9_-]{16,128}$/.test(value);
}
function milliseconds(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0;
}
function fields(raw: unknown, count: number, fail: () => never) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw) || Object.keys(raw).length !== count) fail();
  return raw as Record<string, unknown>;
}
function label(value: unknown): value is string {
  return typeof value === "string" && value.trim().length > 0 && value.length <= 512 && !/[\u0000-\u001f]/u.test(value);
}
export function parseAudioUsage(raw: unknown, fail: () => never): PluginAudioUsageEvent {
  const {session,scope,action,playedMs} = fields(raw,4,fail);
  if (!usageKey(session) || !usageKey(scope) || !milliseconds(playedMs) ||
      (action !== "open" && action !== "sample" && action !== "settle" && action !== "close") ||
      (action === "open" && playedMs !== 0)) fail();
  return Object.freeze({session,scope,action,playedMs});
}
export function validateUsageOffer(raw: unknown, fail: () => never): PluginAudioUsageOffer {
  const {scope,notice,remainingMs} = fields(raw,3,fail);
  if (!usageKey(scope) || !label(notice) || (remainingMs !== null && !milliseconds(remainingMs))) fail();
  return Object.freeze({scope,notice,remainingMs});
}
export function validateUsageReply(raw: unknown, fail: () => never): PluginAudioUsageReply {
  const {status,message,remainingMs} = fields(raw,3,fail);
  if ((status !== "ok" && status !== "stop") || (message !== null && !label(message)) ||
      (status === "stop" && !message) || (remainingMs !== null && !milliseconds(remainingMs))) fail();
  return Object.freeze({status,message,remainingMs});
}
