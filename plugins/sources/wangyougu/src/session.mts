import { randomUUID } from 'node:crypto';
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import type { MgReadPluginContext } from '@mgread/source-api';
import { check, origin } from './utils.mts';

export const loginPath = '/User/login.html';
export const accountProbe = origin + '/mv?type=12&order=update';
export const loginMessage = '请在「我的」或发现页登录忘忧谷，并在弹窗中输入图形验证码。';
export type Cookies = Record<string, string>;
export type Session = { cookies: Cookies };

function validPair(key: string, value: unknown): value is string {
  return /^[\w!#$%&'*+.^|~-]+$/.test(key) && key !== '__proto__' &&
    typeof value === 'string' && /^[\x21-\x7e]+$/.test(value) && !/[;,"\\]/.test(value);
}

// Only accept an explicitly submitted, single-site jar. Never read browser storage.
export function parseCookieInput(input: string | undefined): Cookies | null {
  const raw = input?.trim();
  if (!raw) return null;
  const cookies: Cookies = Object.create(null);
  const add = (key: string, value: unknown) => {
    if (Object.hasOwn(cookies, key) || !validPair(key, value)) return false;
    cookies[key] = value;
    return true;
  };
  if (raw.startsWith('{') || raw.startsWith('[')) {
    try {
      const parsed = JSON.parse(raw);
      if (Array.isArray(parsed)) {
        for (const item of parsed) {
          if (typeof item?.name !== 'string' || (item.domain != null && !/^\.?wangyougu\.net$/i.test(item.domain)) ||
              !add(item.name, item.value)) return null;
        }
      } else {
        for (const [key, value] of Object.entries(parsed)) if (!add(key, value)) return null;
      }
    } catch {
      return null;
    }
  } else {
    if (/[\r\n\0]/.test(raw)) return null;
    for (const pair of raw.replace(/^cookie\s*:\s*/i, '').split(';')) {
      if (!pair.trim()) continue;
      const eq = pair.indexOf('=');
      if (eq <= 0 || !add(pair.slice(0, eq).trim(), pair.slice(eq + 1).trim())) return null;
    }
  }
  return Object.keys(cookies).length ? cookies : null;
}

export function cookieHeader(jar: Cookies) {
  return Object.entries(jar).map(([key, value]) => key + '=' + value).join('; ');
}

export function mergeSetCookies(jar: Cookies, headers: Headers, sent?: Cookies) {
  for (const raw of headers.getSetCookie()) {
    const [pair, ...attributes] = raw.split(';');
    const eq = pair.indexOf('=');
    if (eq <= 0) continue;
    const key = pair.slice(0, eq).trim();
    const value = pair.slice(eq + 1).trim();
    // Parallel release pages can finish out of order. Keep a more recent rotation.
    if (sent && sent[key] !== jar[key]) continue;
    const attrs = attributes.map(a => a.trim());
    const domain = attrs.find(a => /^domain=/i.test(a));
    if (domain && !/^domain=\.?wangyougu\.net$/i.test(domain)) continue;
    const maxAge = attrs.find(a => /^max-age=/i.test(a))?.slice(8);
    const expires = attrs.find(a => /^expires=/i.test(a))?.slice(8);
    const expired = maxAge != null ? Number(maxAge) <= 0 : expires && Date.parse(expires) <= Date.now();
    if (!value || /^deleted$/i.test(value) || expired) delete jar[key];
    else if (validPair(key, value)) jar[key] = value;
  }
}

export async function siteFetch(ctx: MgReadPluginContext, path: string, jar: Cookies, init: RequestInit = {}) {
  const url = new URL(path, origin);
  check(url.origin === origin && url.protocol === 'https:' && !url.username && !url.password);
  const headers = new Headers(init.headers);
  if (!headers.has('Referer')) headers.set('Referer', origin + '/');
  if (Object.keys(jar).length) headers.set('Cookie', cookieHeader(jar));
  // Neither a password POST nor an authenticated GET may follow an arbitrary redirect.
  return ctx.http.fetch(url.href, {
    signal: AbortSignal.timeout(15000), ...init, headers, redirect: 'manual', sensitive: true,
  });
}

export async function readHtml(response: Response) {
  const html = await response.text();
  const location = response.headers.get('location');
  if (location && response.status >= 300 && response.status < 400) {
    const url = new URL(location, origin);
    if (url.origin === origin && /^\/User\/login(?:\.html)?$/i.test(url.pathname)) return null;
  }
  if (response.status === 401) return null;
  check(response.ok, '忘忧谷请求失败，请稍后重试。');
  if (/请登录后访问|请先登录|class=["']login-form["']|action=["']\/User\/login\.html["']/iu.test(html)) return null;
  return html;
}

// The anonymous endpoint returns a login notice with HTTP 200. An arbitrary 200,
// error document or verification page cannot establish the account's access.
export function isMemberListing(html: string) {
  return /<div\s+class="mone\s+prel">/iu.test(html) && /<a\b[^>]*href="\/m_[a-z0-9]+\.html"/iu.test(html);
}

export class SessionStore {
  private readonly ctx: MgReadPluginContext;
  private readonly file: string;
  private current?: Session;
  private retired = false;
  private writes = Promise.resolve();

  constructor(ctx: MgReadPluginContext) {
    this.ctx = ctx;
    this.file = join(ctx.dataDir, 'session.json');
  }

  retire() {
    this.retired = true;
  }

  // Serialize file updates, never network or UI waits. A new login/logout replaces
  // the Session object, invalidating both pending responses and the old content cache.
  private serial<T>(run: () => Promise<T>): Promise<T> {
    const result = this.writes.then(run);
    this.writes = result.then(() => {}, () => {});
    return result;
  }

  load() {
    return this.serial(async () => {
      if (!this.current) {
        let cookies: Cookies | null = null;
        try {
          const stored = JSON.parse(await readFile(this.file, 'utf8'));
          // Keep the v1 session.json written by the original 1.0.5 plugin.
          if (stored?.version === 1 && stored.cookies) cookies = parseCookieInput(JSON.stringify(stored.cookies));
        } catch (error) {
          if (!(error instanceof SyntaxError) && (error as NodeJS.ErrnoException).code !== 'ENOENT') throw error;
        }
        this.current = { cookies: cookies ?? {} };
      }
      return this.current;
    });
  }

  assertCurrent(session: Session) {
    check(!this.retired && this.current === session, '忘忧谷账号已切换，请刷新。');
  }

  private async persist(cookies: Cookies) {
    if (!Object.keys(cookies).length) {
      await rm(this.file, { force: true });
      return;
    }
    await mkdir(this.ctx.dataDir, { recursive: true });
    const tmp = this.file + '.' + randomUUID() + '.tmp';
    try {
      await writeFile(tmp, JSON.stringify({ version: 1, cookies }), { flag: 'wx', mode: 0o600 });
      await rename(tmp, this.file);
    } finally {
      await rm(tmp, { force: true });
    }
  }

  replace(previous: Session, cookies: Cookies) {
    return this.serial(async () => {
      this.assertCurrent(previous);
      await this.persist(cookies);
      this.current = { cookies };
    });
  }

  async html(session: Session, path: string, timeoutMs = 15000): Promise<string> {
    this.assertCurrent(session);
    const sent = session.cookies;
    if (!Object.keys(sent).length) this.ctx.errors.raise({ code: 'interaction_required', message: loginMessage });
    const response = await siteFetch(this.ctx, path, sent, { signal: AbortSignal.timeout(timeoutMs) });
    const html = await readHtml(response);
    return this.serial(async () => {
      this.assertCurrent(session);
      // A challenge page can set anonymous cookies. Keep the prior identity
      // until the protected list or a definite login prompt is recognizable.
      if (path === accountProbe && html !== null) check(isMemberListing(html), '暂时无法确认登录状态。');
      const next = { ...session.cookies };
      mergeSetCookies(next, response.headers, sent);
      if (html === null || !Object.keys(next).length) {
        // An expired request using pre-rotation cookies must not log the user out.
        check(session.cookies === sent, '忘忧谷会话已更新，请刷新。');
        await this.persist({});
        this.current = { cookies: {} };
        this.ctx.errors.raise({ code: 'interaction_required', message: loginMessage });
      }
      if (cookieHeader(next) !== cookieHeader(session.cookies)) {
        await this.persist(next);
        session.cookies = next;
      }
      return html;
    });
  }
}
