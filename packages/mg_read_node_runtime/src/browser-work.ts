/**
 * One arbiter per host and source, shared by hot-reloaded plugin contexts.
 * Waiting continuations resume in the caller's async context. Never call a
 * plugin callback from a previous caller's release/abort listener.
 */
import { AsyncLocalStorage } from "node:async_hooks";
import { PluginManagerError } from "./plugin-manager-contract.js";

export type BrowserScope = { readonly deadlineUnixMs: string; readonly signal: AbortSignal };
export interface BrowserPriority { value: number }
const priorities = new WeakMap<AbortSignal, BrowserPriority>();
export function bindBrowserPriority(signal: AbortSignal, priority: BrowserPriority): void {
  priorities.set(signal, priority);
}
function priorityOf(scope: BrowserScope): number {
  return priorities.get(scope.signal)?.value ?? 0;
}
export function background(scope: BrowserScope): boolean {
  return priorityOf(scope) > 0;
}

interface Waiter {
  readonly start: () => void;
  readonly stop: () => void;
  readonly rank: () => number;
}

export class BrowserQueue {
  readonly #pending = new Set<Waiter>();
  #active: Waiter | undefined;

  cancel(): void {
    for (const waiter of this.#pending) waiter.stop();
    this.#active?.stop();
  }

  async run<T>(
    scope: BrowserScope, timeoutMs: number, work: (signal: AbortSignal, deadline: number) => Promise<T>,
  ): Promise<T> {
    const started = Date.now();
    const deadline = Math.min(started + timeoutMs, Number(scope.deadlineUnixMs));
    if (scope.signal.aborted) throw new PluginManagerError("cancelled");
    if (!Number.isFinite(deadline) || deadline <= started) throw new PluginManagerError("timeout");
    if (this.#pending.size >= 128) throw new PluginManagerError("overloaded");

    const abort = new AbortController();
    const ready = Promise.withResolvers<void>();
    const interrupted = Promise.withResolvers<never>();
    const stop = (code: "cancelled" | "timeout") => {
      if (abort.signal.aborted) return;
      const reason = new PluginManagerError(code);
      this.#pending.delete(waiter);
      interrupted.reject(reason);
      abort.abort(reason);
    };
    const waiter: Waiter = {
      start: () => ready.resolve(),
      stop: () => stop("cancelled"),
      // A waiting download gains one level every ten seconds. Ties stay FIFO.
      rank: () => Math.max(0, priorityOf(scope) - Math.floor((Date.now() - started) / 10_000)),
    };
    const timer = setTimeout(() => stop("timeout"), deadline - started);
    scope.signal.addEventListener("abort", waiter.stop, { once: true });
    this.#pending.add(waiter);
    this.#advance();
    try {
      await Promise.race([ready.promise, interrupted.promise]);
      abort.signal.throwIfAborted();
      if (Date.now() >= deadline) throw new PluginManagerError("timeout");
      // A provider or user callback can ignore cancellation. Its eventual
      // settlement stays observed but cannot retain this queue or its page.
      const result = await Promise.race([work(abort.signal, deadline), interrupted.promise]);
      abort.signal.throwIfAborted();
      if (Date.now() >= deadline) throw new PluginManagerError("timeout");
      return result;
    } finally {
      clearTimeout(timer);
      scope.signal.removeEventListener("abort", waiter.stop);
      this.#pending.delete(waiter);
      if (this.#active === waiter) {
        this.#active = undefined;
        this.#advance();
      }
    }
  }

  #advance(): void {
    if (this.#active || !this.#pending.size) return;
    let next: Waiter | undefined;
    for (const candidate of this.#pending) {
      if (!next || candidate.rank() < next.rank()) next = candidate;
    }
    if (!next) return;
    this.#pending.delete(next);
    this.#active = next;
    next.start();
  }
}

export interface BrowserLease {
  readonly owner: BrowserWork;
  readonly scope: BrowserScope;
  readonly queue: BrowserQueue;
  readonly controls: BrowserQueue;
  active: boolean;
}

export const currentLease = new AsyncLocalStorage<BrowserLease>();

export class BrowserWork {
  readonly queue = new BrowserQueue();
  readonly controls = new BrowserQueue();
  readonly documents = new WeakMap<AbortSignal, number>();
  generation = 0;
  document = 0;

  checkIndependent(): void {
    // Includes detached continuations after the callback returned.
    if (currentLease.getStore()?.owner === this) throw new PluginManagerError("invalid_request");
  }

  moved(scope: BrowserScope): void {
    this.documents.set(scope.signal, ++this.document);
  }

  verify(scope: BrowserScope): void {
    const previous = this.documents.get(scope.signal);
    if (previous !== undefined && previous !== this.document) throw new PluginManagerError("cancelled");
  }

  interrupt(): void {
    this.document++;
    this.controls.cancel();
    this.queue.cancel();
  }
}

const hosts = new WeakMap<object, Map<string, BrowserWork>>();

export function browserWork(provider: object | undefined, pluginId: string): BrowserWork {
  if (!provider) return new BrowserWork();
  let sources = hosts.get(provider);
  if (!sources) hosts.set(provider, sources = new Map());
  let work = sources.get(pluginId);
  if (!work) sources.set(pluginId, work = new BrowserWork());
  return work;
}
