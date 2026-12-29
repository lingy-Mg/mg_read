import type {
  MgReadPluginContext, PluginDialogReply, PluginDialogSubmission, PluginDiscoveryFormDialogComponent,
} from '@mgread/source-api';
import {
  accountProbe, cookieHeader, isMemberListing, loginMessage, loginPath, mergeSetCookies,
  parseCookieInput, readHtml, siteFetch, type Cookies, type SessionStore,
} from './session.mts';
import { origin, text } from './utils.mts';

const verifyPath = '/User/verify.html';
const loginId = 'wangyougu-login';
const logoutId = 'wangyougu-logout';
const cookieImportId = 'wangyougu-cookie-import';
const cookieExportId = 'wangyougu-cookie-export';

export function loginForm(description = loginMessage): PluginDiscoveryFormDialogComponent {
  return {
    type: 'formDialog',
    id: loginId,
    label: '账号登录',
    title: '登录忘忧谷',
    description,
    fields: [
      { id: 'username', kind: 'text', label: '邮箱', maxLength: 128 },
      { id: 'password', kind: 'password', label: '密码', maxLength: 64 },
    ],
    requestLabel: null,
    submitLabel: '登录',
  };
}

export function logoutForm(): PluginDiscoveryFormDialogComponent {
  return {
    type: 'formDialog',
    id: logoutId,
    label: '退出登录',
    title: '退出忘忧谷',
    description: '清除本机保存的忘忧谷登录会话。',
    fields: [],
    requestLabel: null,
    submitLabel: '退出登录',
  };
}

export function cookieImportForm(ctx: MgReadPluginContext): PluginDiscoveryFormDialogComponent {
  return {
    type: 'formDialog',
    id: cookieImportId,
    label: '导入 Cookie',
    title: '导入忘忧谷 Cookie',
    description: '仅粘贴本人账号的忘忧谷 Cookie（支持请求头或 JSON 格式）。验证通过后会替换本机保存的忘忧谷会话。',
    fields: [
      { id: 'cookie', kind: 'password', label: '账号 Cookie', maxLength: ctx?.dialog?.maxPasswordLength ?? 1024 },
    ],
    requestLabel: null,
    submitLabel: '验证并导入',
  };
}

export function cookieExportForm(): PluginDiscoveryFormDialogComponent {
  return {
    type: 'formDialog',
    id: cookieExportId,
    label: '导出 Cookie',
    title: '导出忘忧谷 Cookie',
    description: '下一步将显示本机保存的忘忧谷 Cookie。持有者可以登录你的账号，请勿分享或在投屏时打开。',
    fields: [],
    requestLabel: null,
    submitLabel: '查看并导出',
  };
}

// Both dialogs run in the host's isolated, one-use local window. Only the
// captcha answer goes back through the bridge. Never put a cookie in script.
function dialogHtml(body: string) {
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

function buildCaptchaHtml(dataUrl: string) {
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

function buildExportCookieHtml(jar: Cookies) {
  const escaped = cookieHeader(jar).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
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

function reply(state: PluginDialogReply['state'], message: string, accountChanged = false) {
  const dialogReply: PluginDialogReply = {
    state, message, retryAfterSeconds: 0, ...(accountChanged ? { accountChanged: true } : {}),
  };
  return { kind: 'document', document: { components: [] }, dialogReply };
}

async function validateLogin(ctx: MgReadPluginContext, jar: Cookies) {
  if (!Object.keys(jar).length) return false;
  const response = await siteFetch(ctx, accountProbe, jar);
  const html = await readHtml(response);
  if (!html || !isMemberListing(html)) return false;
  mergeSetCookies(jar, response.headers);
  return Object.keys(jar).length > 0;
}

export async function handleDialog(ctx: MgReadPluginContext, store: SessionStore, dialog: PluginDialogSubmission) {
  if (dialog.action === 'cancel') return reply('done', '已取消');
  if (!ctx.dialog || dialog.action !== 'submit') return reply('error', '操作无效。');

  try {
    const previous = await store.load();
    if (dialog.id === logoutId) {
      await store.replace(previous, {});
      return reply('done', '已退出忘忧谷', true);
    }
    if (dialog.id === cookieExportId) {
      if (!Object.keys(previous.cookies).length) return reply('error', '请先登录忘忧谷。');
      await ctx.dialog.openWebView({
        title: '导出忘忧谷 Cookie', html: buildExportCookieHtml(previous.cookies), timeoutMs: 120000,
      });
      return reply('done', '已关闭 Cookie 查看窗口。');
    }
    if (dialog.id === cookieImportId) {
      const jar = parseCookieInput(dialog.values.cookie);
      if (!jar) return reply('error', '请粘贴单个忘忧谷账号的完整 Cookie。');
      if (!await validateLogin(ctx, jar)) return reply('error', '未能验证 Cookie，请检查是否已过期。');
      await store.replace(previous, jar);
      return reply('done', '已导入 Cookie 并登录忘忧谷', true);
    }
    if (dialog.id !== loginId) return reply('error', '操作无效。');

    const username = text(dialog.values.username);
    const password = dialog.values.password;
    if (!username || !password) return reply('error', '请输入邮箱和密码。');

    const jar: Cookies = {};
    const referer = origin + loginPath;
    const captcha = await siteFetch(ctx, verifyPath + '?r=' + Math.random(), jar, { headers: { Referer: referer } });
    const mime = captcha.headers.get('content-type')?.split(';')[0].trim();
    if (!captcha.ok || !mime || !/^image\/(?:png|jpeg|jpg|gif|webp)$/i.test(mime)) {
      return reply('error', '获取验证码失败，请重试。');
    }
    mergeSetCookies(jar, captcha.headers);
    const image = Buffer.from(await captcha.arrayBuffer());
    if (!image.length) return reply('error', '验证码图片为空，请重试。');
    store.assertCurrent(previous);
    const answer = await ctx.dialog.openWebView({
      title: '忘忧谷图形验证码',
      html: buildCaptchaHtml(`data:${mime};base64,${image.toString('base64')}`),
      timeoutMs: 120000,
    });
    const verify = text(answer?.verify);
    if (!verify) return reply('stay', '已取消验证码输入。');

    store.assertCurrent(previous);
    const response = await siteFetch(ctx, loginPath, jar, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        'X-Requested-With': 'XMLHttpRequest',
        Referer: referer, Origin: origin,
      },
      body: new URLSearchParams({ username, password, verify, isremember: '1' }).toString(),
    });
    const result = response.ok && await response.json();
    if (result?.status !== 1 && result?.status !== '1') {
      return reply('error', '登录失败，请检查邮箱、密码和验证码。');
    }
    mergeSetCookies(jar, response.headers);
    if (!await validateLogin(ctx, jar)) return reply('error', '登录状态校验未通过，请重试。');
    await store.replace(previous, jar);
    return reply('done', '已登录忘忧谷', true);
  } catch {
    // Site errors can echo submitted form values. Keep the reply local and bounded.
    return reply('error', '忘忧谷账号操作未完成，请刷新后重试。');
  }
}
