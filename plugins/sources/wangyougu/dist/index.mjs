import { createRequire as __mgreadCreateRequire } from 'node:module'; const require = __mgreadCreateRequire(import.meta.url);

// src/session.mts
import { randomUUID } from "node:crypto";
import { mkdir, readFile, rename, rm, writeFile } from "node:fs/promises";
import { join } from "node:path";

// src/utils.mts
var origin = "https://wangyougu.net";
function check(ok, message = "忘忧谷请求或页面格式无效。") {
  if (!ok) throw new Error(message);
}
function text(value) {
  return typeof value === "string" ? value.replace(/\s+/gu, " ").trim() : "";
}
function decodeHtml(value) {
  if (typeof value !== "string" || !value) return "";
  return value.replace(/&nbsp;/giu, " ").replace(/&amp;/giu, "&").replace(/&lt;/giu, "<").replace(/&gt;/giu, ">").replace(/&quot;/giu, '"').replace(/&#0*39;|&#x0*27;/giu, "'").replace(/&#(\d+);/gu, (_, code) => {
    const n = Number(code);
    return Number.isSafeInteger(n) && n > 0 && n <= 1114111 ? String.fromCodePoint(n) : "";
  }).replace(/&#x([0-9a-f]+);/giu, (_, hex) => {
    const n = parseInt(hex, 16);
    return Number.isSafeInteger(n) && n > 0 && n <= 1114111 ? String.fromCodePoint(n) : "";
  });
}
function stripTags(value) {
  return text(decodeHtml(String(value || "").replace(/<[^>]+>/gu, " ")));
}

// src/session.mts
var loginPath = "/User/login.html";
var accountProbe = origin + "/mv?type=12&order=update";
var loginMessage = "请在「我的」或发现页登录忘忧谷，并在弹窗中输入图形验证码。";
function validPair(key, value) {
  return /^[\w!#$%&'*+.^|~-]+$/.test(key) && key !== "__proto__" && typeof value === "string" && /^[\x21-\x7e]+$/.test(value) && !/[;,"\\]/.test(value);
}
function parseCookieInput(input) {
  const raw = input?.trim();
  if (!raw) return null;
  const cookies = /* @__PURE__ */ Object.create(null);
  const add = (key, value) => {
    if (Object.hasOwn(cookies, key) || !validPair(key, value)) return false;
    cookies[key] = value;
    return true;
  };
  if (raw.startsWith("{") || raw.startsWith("[")) {
    try {
      const parsed = JSON.parse(raw);
      if (Array.isArray(parsed)) {
        for (const item of parsed) {
          if (typeof item?.name !== "string" || item.domain != null && !/^\.?wangyougu\.net$/i.test(item.domain) || !add(item.name, item.value)) return null;
        }
      } else {
        for (const [key, value] of Object.entries(parsed)) if (!add(key, value)) return null;
      }
    } catch {
      return null;
    }
  } else {
    if (/[\r\n\0]/.test(raw)) return null;
    for (const pair of raw.replace(/^cookie\s*:\s*/i, "").split(";")) {
      if (!pair.trim()) continue;
      const eq = pair.indexOf("=");
      if (eq <= 0 || !add(pair.slice(0, eq).trim(), pair.slice(eq + 1).trim())) return null;
    }
  }
  return Object.keys(cookies).length ? cookies : null;
}
function cookieHeader(jar) {
  return Object.entries(jar).map(([key, value]) => key + "=" + value).join("; ");
}
function mergeSetCookies(jar, headers, sent) {
  for (const raw of headers.getSetCookie()) {
    const [pair, ...attributes] = raw.split(";");
    const eq = pair.indexOf("=");
    if (eq <= 0) continue;
    const key = pair.slice(0, eq).trim();
    const value = pair.slice(eq + 1).trim();
    if (sent && sent[key] !== jar[key]) continue;
    const attrs = attributes.map((a) => a.trim());
    const domain = attrs.find((a) => /^domain=/i.test(a));
    if (domain && !/^domain=\.?wangyougu\.net$/i.test(domain)) continue;
    const maxAge = attrs.find((a) => /^max-age=/i.test(a))?.slice(8);
    const expires = attrs.find((a) => /^expires=/i.test(a))?.slice(8);
    const expired = maxAge != null ? Number(maxAge) <= 0 : expires && Date.parse(expires) <= Date.now();
    if (!value || /^deleted$/i.test(value) || expired) delete jar[key];
    else if (validPair(key, value)) jar[key] = value;
  }
}
async function siteFetch(ctx2, path, jar, init = {}) {
  const url = new URL(path, origin);
  check(url.origin === origin && url.protocol === "https:" && !url.username && !url.password);
  const headers = new Headers(init.headers);
  if (!headers.has("Referer")) headers.set("Referer", origin + "/");
  if (Object.keys(jar).length) headers.set("Cookie", cookieHeader(jar));
  return ctx2.http.fetch(url.href, {
    signal: AbortSignal.timeout(15e3),
    ...init,
    headers,
    redirect: "manual",
    sensitive: true
  });
}
async function readHtml(response) {
  const html = await response.text();
  const location = response.headers.get("location");
  if (location && response.status >= 300 && response.status < 400) {
    const url = new URL(location, origin);
    if (url.origin === origin && /^\/User\/login(?:\.html)?$/i.test(url.pathname)) return null;
  }
  if (response.status === 401) return null;
  check(response.ok, "忘忧谷请求失败，请稍后重试。");
  if (/请登录后访问|请先登录|class=["']login-form["']|action=["']\/User\/login\.html["']/iu.test(html)) return null;
  return html;
}
function isMemberListing(html) {
  return /<div\s+class="mone\s+prel">/iu.test(html) && /<a\b[^>]*href="\/m_[a-z0-9]+\.html"/iu.test(html);
}
var SessionStore = class {
  ctx;
  file;
  current;
  retired = false;
  writes = Promise.resolve();
  constructor(ctx2) {
    this.ctx = ctx2;
    this.file = join(ctx2.dataDir, "session.json");
  }
  retire() {
    this.retired = true;
  }
  // Serialize file updates, never network or UI waits. A new login/logout replaces
  // the Session object, invalidating both pending responses and the old content cache.
  serial(run) {
    const result = this.writes.then(run);
    this.writes = result.then(() => {
    }, () => {
    });
    return result;
  }
  load() {
    return this.serial(async () => {
      if (!this.current) {
        let cookies = null;
        try {
          const stored = JSON.parse(await readFile(this.file, "utf8"));
          if (stored?.version === 1 && stored.cookies) cookies = parseCookieInput(JSON.stringify(stored.cookies));
        } catch (error) {
          if (!(error instanceof SyntaxError) && error.code !== "ENOENT") throw error;
        }
        this.current = { cookies: cookies ?? {} };
      }
      return this.current;
    });
  }
  assertCurrent(session) {
    check(!this.retired && this.current === session, "忘忧谷账号已切换，请刷新。");
  }
  async persist(cookies) {
    if (!Object.keys(cookies).length) {
      await rm(this.file, { force: true });
      return;
    }
    await mkdir(this.ctx.dataDir, { recursive: true });
    const tmp = this.file + "." + randomUUID() + ".tmp";
    try {
      await writeFile(tmp, JSON.stringify({ version: 1, cookies }), { flag: "wx", mode: 384 });
      await rename(tmp, this.file);
    } finally {
      await rm(tmp, { force: true });
    }
  }
  replace(previous, cookies) {
    return this.serial(async () => {
      this.assertCurrent(previous);
      await this.persist(cookies);
      this.current = { cookies };
    });
  }
  async html(session, path, timeoutMs = 15e3) {
    this.assertCurrent(session);
    const sent = session.cookies;
    if (!Object.keys(sent).length) this.ctx.errors.raise({ code: "interaction_required", message: loginMessage });
    const response = await siteFetch(this.ctx, path, sent, { signal: AbortSignal.timeout(timeoutMs) });
    const html = await readHtml(response);
    return this.serial(async () => {
      this.assertCurrent(session);
      if (path === accountProbe && html !== null) check(isMemberListing(html), "暂时无法确认登录状态。");
      const next = { ...session.cookies };
      mergeSetCookies(next, response.headers, sent);
      if (html === null || !Object.keys(next).length) {
        check(session.cookies === sent, "忘忧谷会话已更新，请刷新。");
        await this.persist({});
        this.current = { cookies: {} };
        this.ctx.errors.raise({ code: "interaction_required", message: loginMessage });
      }
      if (cookieHeader(next) !== cookieHeader(session.cookies)) {
        await this.persist(next);
        session.cookies = next;
      }
      return html;
    });
  }
};

// src/auth.mts
var verifyPath = "/User/verify.html";
var loginId = "wangyougu-login";
var logoutId = "wangyougu-logout";
var cookieImportId = "wangyougu-cookie-import";
var cookieExportId = "wangyougu-cookie-export";
function loginForm(description = loginMessage) {
  return {
    type: "formDialog",
    id: loginId,
    label: "账号登录",
    title: "登录忘忧谷",
    description,
    fields: [
      { id: "username", kind: "text", label: "邮箱", maxLength: 128 },
      { id: "password", kind: "password", label: "密码", maxLength: 64 }
    ],
    requestLabel: null,
    submitLabel: "登录"
  };
}
function logoutForm() {
  return {
    type: "formDialog",
    id: logoutId,
    label: "退出登录",
    title: "退出忘忧谷",
    description: "清除本机保存的忘忧谷登录会话。",
    fields: [],
    requestLabel: null,
    submitLabel: "退出登录"
  };
}
function cookieImportForm(ctx2) {
  return {
    type: "formDialog",
    id: cookieImportId,
    label: "导入 Cookie",
    title: "导入忘忧谷 Cookie",
    description: "仅粘贴本人账号的忘忧谷 Cookie（支持请求头或 JSON 格式）。验证通过后会替换本机保存的忘忧谷会话。",
    fields: [
      { id: "cookie", kind: "password", label: "账号 Cookie", maxLength: ctx2?.dialog?.maxPasswordLength ?? 1024 }
    ],
    requestLabel: null,
    submitLabel: "验证并导入"
  };
}
function cookieExportForm() {
  return {
    type: "formDialog",
    id: cookieExportId,
    label: "导出 Cookie",
    title: "导出忘忧谷 Cookie",
    description: "下一步将显示本机保存的忘忧谷 Cookie。持有者可以登录你的账号，请勿分享或在投屏时打开。",
    fields: [],
    requestLabel: null,
    submitLabel: "查看并导出"
  };
}
function dialogHtml(body) {
  return `<!doctype html>
<html lang="zh-CN"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'self'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
<style>
  :root { color-scheme: light dark; font: 16px/1.6 system-ui, sans-serif; }
  body { max-width: 24rem; margin: auto; padding: 1.5rem; }
  img { display: block; margin: 1rem auto; max-width: 100%; }
  input, textarea { width: 100%; box-sizing: border-box; padding: .65rem; font: inherit; }
  textarea { height: 9rem; font: 14px/1.5 monospace; }
  button { padding: .6rem 1rem; margin: 1rem .5rem 0 0; font: inherit; }
</style></head><body>${body}</body></html>`;
}
function buildCaptchaHtml(dataUrl) {
  return dialogHtml(`
    <h2>输入图形验证码</h2>
    <p>看不清时请取消并重新登录，获取新的验证码。</p>
    <img alt="图形验证码" src="${dataUrl}">
    <form id="captcha">
      <input id="code" aria-label="验证码" maxlength="8" required autocomplete="off" autofocus>
      <button type="submit">确认</button>
      <button type="button" onclick="window.mgreadDialog.cancel()">取消</button>
    </form>
    <script>
      document.getElementById('captcha').onsubmit = function (event) {
        event.preventDefault();
        window.mgreadDialog.complete({ verify: document.getElementById('code').value.trim() });
      };
    </script>`);
}
function buildExportCookieHtml(jar) {
  const escaped = cookieHeader(jar).replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
  return dialogHtml(`
    <h2>忘忧谷 Cookie</h2>
    <p>仅供本人使用，请勿分享。复制后请及时清理剪贴板。</p>
    <textarea id="value" aria-label="账号 Cookie" readonly spellcheck="false">${escaped}</textarea>
    <button id="copy">复制 Cookie</button>
    <button onclick="window.mgreadDialog.cancel()">关闭</button>
    <p id="status" aria-live="polite"></p>
    <script>
      document.getElementById('copy').onclick = async function () {
        const area = document.getElementById('value');
        const status = document.getElementById('status');
        area.select();
        try {
          await navigator.clipboard.writeText(area.value);
          status.textContent = '已复制到剪贴板';
        } catch {
          status.textContent = '请手动复制选中的内容';
        }
      };
    </script>`);
}
function reply(state, message, accountChanged = false) {
  const dialogReply = {
    state,
    message,
    retryAfterSeconds: 0,
    ...accountChanged ? { accountChanged: true } : {}
  };
  return { kind: "document", document: { components: [] }, dialogReply };
}
async function validateLogin(ctx2, jar) {
  if (!Object.keys(jar).length) return false;
  const response = await siteFetch(ctx2, accountProbe, jar);
  const html = await readHtml(response);
  if (!html || !isMemberListing(html)) return false;
  mergeSetCookies(jar, response.headers);
  return Object.keys(jar).length > 0;
}
async function handleDialog(ctx2, store2, dialog) {
  if (dialog.action === "cancel") return reply("done", "已取消");
  if (!ctx2.dialog || dialog.action !== "submit") return reply("error", "操作无效。");
  try {
    const previous = await store2.load();
    if (dialog.id === logoutId) {
      await store2.replace(previous, {});
      return reply("done", "已退出忘忧谷", true);
    }
    if (dialog.id === cookieExportId) {
      if (!Object.keys(previous.cookies).length) return reply("error", "请先登录忘忧谷。");
      await ctx2.dialog.openWebView({
        title: "导出忘忧谷 Cookie",
        html: buildExportCookieHtml(previous.cookies),
        timeoutMs: 12e4
      });
      return reply("done", "已关闭 Cookie 查看窗口。");
    }
    if (dialog.id === cookieImportId) {
      const jar2 = parseCookieInput(dialog.values.cookie);
      if (!jar2) return reply("error", "请粘贴单个忘忧谷账号的完整 Cookie。");
      if (!await validateLogin(ctx2, jar2)) return reply("error", "未能验证 Cookie，请检查是否已过期。");
      await store2.replace(previous, jar2);
      return reply("done", "已导入 Cookie 并登录忘忧谷", true);
    }
    if (dialog.id !== loginId) return reply("error", "操作无效。");
    const username = text(dialog.values.username);
    const password = dialog.values.password;
    if (!username || !password) return reply("error", "请输入邮箱和密码。");
    const jar = {};
    const referer = origin + loginPath;
    const captcha = await siteFetch(ctx2, verifyPath + "?r=" + Math.random(), jar, { headers: { Referer: referer } });
    const mime = captcha.headers.get("content-type")?.split(";")[0].trim();
    if (!captcha.ok || !mime || !/^image\/(?:png|jpeg|jpg|gif|webp)$/i.test(mime)) {
      return reply("error", "获取验证码失败，请重试。");
    }
    mergeSetCookies(jar, captcha.headers);
    const image = Buffer.from(await captcha.arrayBuffer());
    if (!image.length) return reply("error", "验证码图片为空，请重试。");
    store2.assertCurrent(previous);
    const answer = await ctx2.dialog.openWebView({
      title: "忘忧谷图形验证码",
      html: buildCaptchaHtml(`data:${mime};base64,${image.toString("base64")}`),
      timeoutMs: 12e4
    });
    const verify = text(answer?.verify);
    if (!verify) return reply("stay", "已取消验证码输入。");
    store2.assertCurrent(previous);
    const response = await siteFetch(ctx2, loginPath, jar, {
      method: "POST",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8",
        "X-Requested-With": "XMLHttpRequest",
        Referer: referer,
        Origin: origin
      },
      body: new URLSearchParams({ username, password, verify, isremember: "1" }).toString()
    });
    const result = response.ok && await response.json();
    if (result?.status !== 1 && result?.status !== "1") {
      return reply("error", "登录失败，请检查邮箱、密码和验证码。");
    }
    mergeSetCookies(jar, response.headers);
    if (!await validateLogin(ctx2, jar)) return reply("error", "登录状态校验未通过，请重试。");
    await store2.replace(previous, jar);
    return reply("done", "已登录忘忧谷", true);
  } catch {
    return reply("error", "忘忧谷账号操作未完成，请刷新后重试。");
  }
}

// src/filters.mts
var catOptions = [
  { id: "all", title: "不限" },
  { id: "mv", title: "电影" },
  { id: "tv", title: "剧集" }
];
var typeOptions = [
  { id: "", title: "不限" },
  { id: "1", title: "剧情" },
  { id: "9", title: "喜剧" },
  { id: "18", title: "惊悚" },
  { id: "2", title: "爱情" },
  { id: "4", title: "动作" },
  { id: "14", title: "纪录片" },
  { id: "19", title: "犯罪" },
  { id: "11", title: "恐怖" },
  { id: "17", title: "悬疑" },
  { id: "6", title: "冒险" },
  { id: "20", title: "动画" },
  { id: "5", title: "奇幻" },
  { id: "12", title: "科幻" },
  { id: "21", title: "家庭" },
  { id: "49", title: "历史" },
  { id: "41", title: "战争" },
  { id: "28", title: "传记" },
  { id: "23", title: "音乐" },
  { id: "76", title: "短片" },
  { id: "75", title: "古装" }
];
var orderOptions = [
  { id: "update", title: "资源更新" },
  { id: "id", title: "添加时间" },
  { id: "score", title: "豆瓣评分" }
];
var qualityOptions = [
  { id: "", title: "不限" },
  { id: "10", title: "4K" },
  { id: "6", title: "蓝光原盘" },
  { id: "5", title: "Remux" },
  { id: "4", title: "BluRay-1080P" },
  { id: "3", title: "BluRay-720P" },
  { id: "2", title: "WEB-1080P" },
  { id: "1", title: "WEB-720P" },
  { id: "-1", title: "HDTV/HDRip/DVDRip" },
  { id: "-2", title: "TS/CAM/HC/DVDScr" },
  { id: "7", title: "BluRay-3D" }
];
var defaultFilter = { cat: "mv", type: "12", order: "update", quality: "" };
var catTitleMap = new Map(catOptions.map((o) => [o.id, o.title]));
var typeTitleMap = new Map(typeOptions.map((o) => [o.id, o.title]));
var orderTitleMap = new Map(orderOptions.map((o) => [o.id, o.title]));
var qualityTitleMap = new Map(qualityOptions.map((o) => [o.id, o.title]));
function encodeFilter(f) {
  return `f:${f.cat}:${f.type}:${f.order}:${f.quality}`;
}
function parseFilter(target) {
  if (target == null) return { ...defaultFilter };
  if (typeof target !== "string" || !target.startsWith("f:")) return null;
  const parts = target.split(":");
  if (parts.length !== 5) return null;
  const [, cat, type, order, quality] = parts;
  if (!catTitleMap.has(cat) || !typeTitleMap.has(type) || !orderTitleMap.has(order) || !qualityTitleMap.has(quality)) {
    return null;
  }
  return { cat, type, order, quality };
}
function buildListingUrl(filter, query, page) {
  if (filter) {
    const pathname = filter.cat === "all" ? "/" : `/${filter.cat}`;
    const u2 = new URL(pathname, origin);
    if (filter.type) u2.searchParams.set("type", filter.type);
    if (filter.cat === "all") {
      if (filter.quality) u2.searchParams.set("quality", filter.quality);
    } else {
      u2.searchParams.set("order", filter.order || "update");
    }
    if (page > 1) u2.searchParams.set("p", String(page));
    return u2.href;
  }
  check(query);
  const u = new URL("/search", origin);
  u.searchParams.set("q", query);
  if (page > 1) u.searchParams.set("p", String(page));
  return u.href;
}
function filterSectionTitle(f) {
  const parts = [];
  if (f.cat !== "all") parts.push(catTitleMap.get(f.cat));
  if (f.type) parts.push(typeTitleMap.get(f.type));
  if (f.cat === "all" && f.quality) parts.push(qualityTitleMap.get(f.quality));
  if (f.cat !== "all") parts.push(orderTitleMap.get(f.order));
  return parts.length ? parts.join(" · ") : "全部最新资源";
}
function filterComponents(f) {
  const chips = (id, options, currentId, buildNext, icon = "category") => ({
    type: "categoryCollection",
    id,
    layout: "chips",
    categories: options.map((opt) => {
      const active = opt.id === currentId;
      return {
        id: `${id}-${opt.id || "all"}`,
        title: active ? `✓ ${opt.title}` : opt.title,
        target: encodeFilter(buildNext(opt.id)),
        count: null,
        url: null,
        icon
      };
    })
  });
  const list = [
    chips("filter-cat", catOptions, f.cat, (cat) => ({ ...f, cat }), "video"),
    chips("filter-type", typeOptions, f.type, (type) => ({ ...f, type }), "category")
  ];
  if (f.cat === "all") {
    list.push(chips("filter-quality", qualityOptions, f.quality, (quality) => ({ ...f, quality }), "category"));
  } else {
    list.push(chips("filter-order", orderOptions, f.order, (order) => ({ ...f, order }), "category"));
  }
  return list;
}

// src/parser.mts
function coverUrl(ctx2, value) {
  if (!value || /bs-docs-masthead-pattern\.png/i.test(value)) return null;
  let url;
  try {
    url = new URL(decodeHtml(value), origin);
  } catch {
    return null;
  }
  if (url.origin !== origin || url.protocol !== "https:" || url.username || url.password || !/^\/Uploads\/Picture\/[\w./-]+\.(?:jpe?g|png|webp|gif)$/iu.test(url.pathname)) return null;
  url.search = url.hash = "";
  return ctx2.resource.proxy({ kind: "image", url: url.href, headers: { Referer: origin + "/" } });
}
function summary(ctx2, id, title, image, extra = {}) {
  return {
    id,
    title,
    contentKind: "video",
    coverOrientation: "portrait",
    author: extra.author || null,
    url: `${origin}/m_${id.slice(2)}.html`,
    coverUrl: coverUrl(ctx2, image),
    description: extra.description || null,
    language: "zh-CN",
    status: "unknown",
    access: "unknown",
    wordCount: null,
    chapterCount: null,
    publishedAt: null,
    updatedAt: null,
    latestChapter: null,
    categories: extra.categories || [],
    tags: [],
    attributes: []
  };
}
function extractAttr(tag, name) {
  const re = new RegExp(`\\b${name}=["']([^"']*)["']`, "iu");
  return re.exec(tag)?.[1] || "";
}
function extractImgSrc(block) {
  const imgs = block.match(/<img\b[^>]*>/giu) || [];
  for (const img of imgs) {
    const orig = extractAttr(img, "data-original") || extractAttr(img, "data-src");
    if (orig && !/bs-docs-masthead-pattern\.png/i.test(orig)) return orig;
    const src = extractAttr(img, "src");
    if (src && !/bs-docs-masthead-pattern\.png/i.test(src)) return src;
  }
  return "";
}
function parseListingCards(ctx2, html, categoryTitle = null) {
  const blocks = html.split(/<div\s+class="mone\s+prel">/iu).slice(1);
  const seen = /* @__PURE__ */ new Map();
  for (const rawBlock of blocks) {
    const block = rawBlock.split(/<div\s+class="pagelist/iu, 1)[0];
    const linkMatch = /<a\b[^>]*href="\/m_([a-zA-Z0-9]+)\.html"[^>]*>/iu.exec(block);
    if (!linkMatch) continue;
    const id = "m:" + linkMatch[1];
    const h5Match = /<h5\b[^>]*>[\s\S]*?<a\b[^>]*>([\s\S]*?)<\/a>/iu.exec(block);
    const titleAttr = decodeHtml(extractAttr(linkMatch[0], "title")).replace(/\s*\(\d{4}\)\s*$/u, "");
    const title = stripTags(h5Match?.[1] || "") || text(titleAttr);
    if (!title || seen.has(id)) continue;
    const actorMatch = /<p>\s*主演：([\s\S]*?)<\/p>/iu.exec(block);
    const author = actorMatch ? stripTags(actorMatch[1]) : null;
    seen.set(id, summary(ctx2, id, title, extractImgSrc(block), {
      author: author || null,
      categories: categoryTitle ? [categoryTitle] : []
    }));
  }
  return [...seen.values()];
}
function parseHomeTableRows(ctx2, html, categoryTitle = null) {
  const table = /<table\b[^>]*class="[^"]*\bdata\b[^"]*"[^>]*>[\s\S]*?<\/table>/iu.exec(html)?.[0] || "";
  const seen = /* @__PURE__ */ new Map();
  const trRe = /<tr\b[^>]*>([\s\S]*?)<\/tr>/giu;
  let tr;
  while ((tr = trRe.exec(table)) !== null) {
    const rowHtml = tr[1];
    const link = /<a\b[^>]*href="\/m_([a-zA-Z0-9]+)\.html"[^>]*>([\s\S]*?)<\/a>/iu.exec(rowHtml);
    if (!link) continue;
    const id = "m:" + link[1];
    const titleAttr = decodeHtml(extractAttr(link[0], "title")).replace(/\s*\(\d{4}\)\s*$/u, "");
    const title = stripTags(link[2]) || text(titleAttr);
    if (!title || seen.has(id)) continue;
    seen.set(id, summary(ctx2, id, title, extractImgSrc(rowHtml), {
      categories: categoryTitle ? [categoryTitle] : []
    }));
  }
  return [...seen.values()];
}
function parseSearchCards(ctx2, html) {
  const blocks = html.split(/<div\s+class="minfo\s+clearfix">/iu).slice(1);
  const seen = /* @__PURE__ */ new Map();
  for (const rawBlock of blocks) {
    const block = rawBlock.split(/<div\s+class="pagelist/iu, 1)[0];
    const h4Match = /<h4\b[^>]*class="[^"]*\bnomt\b[^"]*"[^>]*>[\s\S]*?<a\b[^>]*href="\/m_([a-zA-Z0-9]+)\.html"[^>]*>([\s\S]*?)<\/a>/iu.exec(block);
    const fallbackLink = h4Match || /<a\b[^>]*href="\/m_([a-zA-Z0-9]+)\.html"[^>]*title="([^"]*)"/iu.exec(block);
    if (!fallbackLink) continue;
    const id = "m:" + fallbackLink[1];
    const title = stripTags(fallbackLink[2] || "").replace(/\s*\(\d{4}\)\s*$/u, "");
    if (!title || seen.has(id)) continue;
    seen.set(id, summary(ctx2, id, title, extractImgSrc(block)));
  }
  return [...seen.values()];
}
function parseNextPage(html, currentPage) {
  const pagelist = /<div\s+class="pagelist\b[\s\S]*?<\/div>/iu.exec(html)?.[0] || "";
  if (!pagelist) return null;
  const nextAnchor = /<a\b[^>]*class="[^"]*\bnext\b[^"]*"[^>]*>/iu.exec(pagelist)?.[0];
  if (!nextAnchor) return null;
  const href = decodeHtml(extractAttr(nextAnchor, "href"));
  if (!href) return null;
  try {
    const u = new URL(href, origin);
    if (u.origin !== origin) return null;
    const next = Number(u.searchParams.get("p"));
    return Number.isSafeInteger(next) && next === currentPage + 1 ? next : null;
  } catch {
    return null;
  }
}
function base32ToHex(base32) {
  const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
  let bits = 0;
  let value = 0;
  const bytes = [];
  for (const ch of base32.toUpperCase()) {
    const idx = alphabet.indexOf(ch);
    if (idx < 0) return null;
    value = value << 5 | idx;
    bits += 5;
    if (bits >= 8) {
      bytes.push(value >>> bits - 8 & 255);
      bits -= 8;
    }
  }
  if (bytes.length !== 20) return null;
  return bytes.map((b) => b.toString(16).padStart(2, "0")).join("");
}
function extractBtihFromMagnet(magnetHref) {
  try {
    const u = new URL(decodeHtml(magnetHref));
    if (u.protocol !== "magnet:") return null;
    for (const xt of u.searchParams.getAll("xt")) {
      const m40 = /^urn:btih:([a-f0-9]{40})$/i.exec(xt);
      if (m40) return m40[1].toLowerCase();
      const m32 = /^urn:btih:([a-z2-7]{32})$/i.exec(xt);
      if (m32) return base32ToHex(m32[1]);
    }
  } catch {
  }
  return null;
}
function parseDetailPage(html) {
  const h1Raw = /<h1\b[^>]*>([\s\S]*?)<\/h1>/iu.exec(html)?.[1] || "";
  const title = stripTags(h1Raw.replace(/<small\b[\s\S]*?<\/small>/giu, ""));
  const minfoBlock = /<div\s+class="minfo\b[\s\S]*?(?=<div\s+class="related\b|<\/main>|$)/iu.exec(html)?.[0] || html;
  const cover = extractImgSrc(minfoBlock);
  const metaLines = [];
  const categories = [];
  let author = null;
  const liRe = /<li\b[^>]*class="[^"]*\bclearfix\b[^"]*"[^>]*>([\s\S]*?)<\/li>/giu;
  let li;
  while ((li = liRe.exec(minfoBlock)) !== null) {
    const line = stripTags(li[1]);
    if (!line) continue;
    if (/^(?:类型|地区|导演|编剧|主演|imdb|豆瓣)[:：]/iu.test(line)) {
      metaLines.push(line);
      if (/^导演[:：]/iu.test(line)) author = line.replace(/^导演[:：]\s*/u, "") || null;
      if (/^类型[:：]/iu.test(line)) {
        for (const tag of line.replace(/^类型[:：]\s*/u, "").split(/[\s/、,]+/u)) {
          if (tag && categories.length < 6) categories.push(tag);
        }
      }
    }
  }
  const allres = /<div\s+class="related\s+allres"[\s\S]*?(?=<div\s+class="related\s+(?!allres)|<\/main>|$)/iu.exec(html)?.[0] || "";
  const paths = /* @__PURE__ */ new Set();
  const rows = [];
  const trRe = /<tr\b[^>]*>([\s\S]*?)<\/tr>/giu;
  let tr;
  while ((tr = trRe.exec(allres)) !== null) {
    const rowHtml = tr[1];
    const link = /<a\b[^>]*href="(\/r_[a-zA-Z0-9]+\.html)"[^>]*>([\s\S]*?)<\/a>/iu.exec(rowHtml);
    if (!link) continue;
    const name = stripTags(link[2]);
    if (!name || paths.has(link[1])) continue;
    paths.add(link[1]);
    const tds = [...rowHtml.matchAll(/<td\b[^>]*>([\s\S]*?)<\/td>/giu)].map((m) => stripTags(m[1]));
    const size = tds[1] || "";
    const date = tds[2] || "";
    rows.push({ resourcePath: link[1], name, size, date });
  }
  return { title, cover, author, categories, description: metaLines.join("\n"), rows };
}
function parseResourcePage(html) {
  const magnetMatch = /href="(magnet:\?[^"]+)"/iu.exec(html);
  const hash = magnetMatch ? extractBtihFromMagnet(magnetMatch[1]) : null;
  const introRaw = /<section\b[^>]*id="contents"[^>]*>([\s\S]*?)<\/section>/iu.exec(html)?.[1] || "";
  const intro = stripTags(introRaw);
  return { hash, intro };
}

// src/index.mts
var groupId = "mgread.btih.v1";
var ctx;
var store;
function activate(context) {
  store?.retire();
  ctx = context;
  store = new SessionStore(context);
}
var listings = /* @__PURE__ */ new WeakMap();
async function listing({ cursor, pageSize }, query, filter) {
  const scope = filter ? encodeFilter(filter) : "search:" + query;
  const position = cursor == null ? [scope, 1, 0] : JSON.parse(cursor);
  check(Array.isArray(position) && position.length === 3);
  const [key, page, offset] = position;
  check(key === scope && Number.isSafeInteger(page) && page > 0 && Number.isSafeInteger(offset) && offset >= 0);
  const url = buildListingUrl(filter, query, page);
  const session = await store.load();
  const cached = listings.get(session);
  let html;
  if (offset > 0 && cached?.url === url && cached.until > Date.now()) {
    html = cached.html;
  } else {
    html = await store.html(session, url);
    listings.set(session, { url, until: Date.now() + 3e4, html });
  }
  const genreLabel = filter?.type ? typeTitleMap.get(filter.type) : null;
  const all = !filter ? parseSearchCards(ctx, html) : filter.cat === "all" ? parseHomeTableRows(ctx, html, genreLabel) : parseListingCards(ctx, html, genreLabel);
  const items = all.slice(offset, offset + pageSize);
  const end = offset + items.length;
  const next = end < all.length ? [scope, page, end] : [scope, parseNextPage(html, page), 0];
  return { items, nextCursor: next[1] && items.length ? JSON.stringify(next) : null };
}
async function search(request) {
  const query = text(request.query);
  if (!query) return { items: [], nextCursor: null, totalCount: 0 };
  return { ...await listing(request, query, null), totalCount: null };
}
async function searchSuggestions() {
  return { items: [], nextCursor: null };
}
function requiresLogin(error) {
  return error?.code === "interaction_required";
}
async function discover(request) {
  if (request.dialog) return handleDialog(ctx, store, request.dialog);
  const { target, collectionId, cursor } = request;
  const filter = parseFilter(target);
  check(filter && (collectionId == null ? cursor == null : collectionId === "results" && target && cursor));
  try {
    const result = await listing(request, null, filter);
    const items = result.items.map((content) => ({ content, rank: null, metric: null, recommendation: null }));
    const continuation = result.nextCursor ? { target: encodeFilter(filter), cursor: result.nextCursor } : null;
    if (collectionId != null) return { kind: "append", collectionId, items, continuation };
    const section = {
      type: "section",
      id: "results-section",
      title: filterSectionTitle(filter),
      subtitle: null,
      icon: "video",
      children: [{ type: "contentCollection", id: "results", layout: "coverGrid", items, continuation }]
    };
    return { kind: "document", document: { components: [...filterComponents(filter), section] } };
  } catch (error) {
    if (target != null || !ctx.dialog || !requiresLogin(error)) throw error;
    return {
      kind: "document",
      document: {
        components: [
          { type: "text", id: "login-tip", text: loginMessage },
          loginForm(),
          cookieImportForm(ctx)
        ]
      }
    };
  }
}
var details = /* @__PURE__ */ new WeakMap();
async function detailFor(session, id, refresh) {
  const match = /^m:([a-zA-Z0-9]+)$/.exec(id);
  check(match);
  const cached = details.get(session);
  if (!refresh && cached?.id === id && cached.until > Date.now()) return cached.page;
  const page = store.html(session, "/m_" + match[1] + ".html").then((html) => {
    const parsed = parseDetailPage(html);
    check(parsed.title, "未能解析影片详情标题。");
    return parsed;
  });
  details.set(session, { id, until: Date.now() + 3e4, page });
  try {
    return await page;
  } catch (error) {
    if (details.get(session)?.page === page) details.delete(session);
    throw error;
  }
}
async function getDetail({ id, refresh }) {
  const session = await store.load();
  const movie = await detailFor(session, id, refresh);
  store.assertCurrent(session);
  const description = [movie.description, movie.intro].filter(Boolean).join("\n\n") || null;
  return {
    ...summary(ctx, id, movie.title, movie.cover, { author: movie.author, categories: movie.categories, description }),
    aliases: [],
    catalogUrl: origin + "/m_" + id.slice(2) + ".html"
  };
}
async function resolveChapters(session, movie) {
  const hashes = /* @__PURE__ */ new Set();
  const items = [];
  for (let start = 0; start < movie.rows.length; start += 4) {
    const rows = await Promise.all(movie.rows.slice(start, start + 4).map(async (row) => {
      const html = await store.html(session, row.resourcePath, 8e3);
      return { ...row, ...parseResourcePage(html) };
    }));
    for (const row of rows) {
      if (!movie.intro && row.intro) movie.intro = row.intro;
      if (!row.hash || hashes.has(row.hash)) continue;
      hashes.add(row.hash);
      items.push({
        id: "btih:" + row.hash,
        title: [row.size, row.date, row.name].filter(Boolean).join(" · "),
        order: items.length,
        url: null,
        volumeTitle: "磁力资源",
        wordCount: null,
        updatedAt: null,
        isLocked: false,
        attributes: []
      });
    }
  }
  if (movie.rows.length && !items.length) {
    ctx.errors.raise({ code: "source_media_resolution_failed", message: "未能读取磁力资源，请刷新后重试。" });
  }
  return items;
}
async function getChapters({ id, groupId: requested, refresh }) {
  check(requested == null || requested === groupId);
  const session = await store.load();
  const movie = await detailFor(session, id, refresh);
  movie.catalog ??= resolveChapters(session, movie).catch((error) => {
    delete movie.catalog;
    throw error;
  });
  const items = await movie.catalog;
  store.assertCurrent(session);
  return {
    items,
    groups: items.length ? [{ id: groupId, title: "磁力资源", order: 0, episodes: items }] : []
  };
}
async function getContent() {
  ctx.errors.raise({
    code: "source_media_resolution_failed",
    message: "请在支持 BT 的 MgRead 详情页选择磁力资源，再选要播放的文件。"
  });
}
var account = {
  async getState() {
    const session = await store.load();
    if (!Object.keys(session.cookies).length) return { status: "signedOut", components: [loginForm()] };
    try {
      await store.html(session, accountProbe);
      return {
        status: "signedIn",
        components: [logoutForm()],
        entries: [{ id: "cookies", label: "管理 Cookie", target: "cookies" }]
      };
    } catch (error) {
      if (requiresLogin(error)) {
        return { status: "signedOut", components: [loginForm("登录会话已失效，请重新登录。")] };
      }
    }
    return { status: "unknown", components: [logoutForm()] };
  },
  async getPage({ target, collectionId, cursor }) {
    check(target === "cookies" && collectionId == null && cursor == null);
    if (!Object.keys((await store.load()).cookies).length) ctx.errors.raise("interaction_required");
    return { kind: "document", document: { components: [cookieImportForm(ctx), cookieExportForm()] } };
  }
};
export {
  account,
  activate,
  discover,
  getChapters,
  getContent,
  getDetail,
  search,
  searchSuggestions
};
