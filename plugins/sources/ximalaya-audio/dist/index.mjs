import { createRequire as __mgreadCreateRequire } from 'node:module'; const require = __mgreadCreateRequire(import.meta.url);

// src/member-store.mts
import { readFile, rename, rm, writeFile } from "node:fs/promises";
import { randomUUID as randomUUID2 } from "node:crypto";
import { join } from "node:path";

// src/account.mts
import { constants, createHash, createDecipheriv, createPublicKey, publicEncrypt, randomUUID } from "node:crypto";

// src/auth-policy.mts
function canonical(p) {
  const m = /* @__PURE__ */ new Map();
  if (p.mobile !== void 0) m.set("mobile", p.mobile);
  if (p.sendType !== void 0) m.set("sendType", p.sendType);
  if (p.biz !== void 0) m.set("biz", p.biz);
  if (p.nonce !== void 0) m.set("nonce", p.nonce);
  if (p.fdsOtp !== void 0) m.set("fdsOtp", p.fdsOtp);
  if (p.code !== void 0) m.set("code", p.code);
  if (p.smsKey !== void 0) m.set("smsKey", p.smsKey);
  if (p.deviceId !== void 0) m.set("deviceId", p.deviceId);
  if (p.timestamp !== void 0) m.set("timestamp", p.timestamp);
  if (p.uid !== void 0) m.set("uid", p.uid);
  return Array.from(m.keys()).sort().map((k) => k + "=" + m.get(k) + "&").join("");
}
function validCredentials(token, device) {
  return /^[1-9][0-9]{0,19}&[A-Za-z0-9._~+/=\-]{1,8192}$/.test(token) && /^[A-Za-z0-9_.:\-]{1,128}$/.test(device);
}
var SmsCooldown = class {
  until = 0;
  sent(now) {
    this.until = now + 18e4;
  }
  failed() {
    this.until = 0;
  }
  remaining(now) {
    return Math.max(0, Math.ceil((this.until - now) / 1e3));
  }
};
function normalizedBase64(value) {
  if (value.length > 4194304) throw new Error("编码数据过大");
  const text2 = value.replace(/\s/g, "").replace(/-/g, "+").replace(/_/g, "/");
  if (!/^[A-Za-z0-9+/]*={0,2}$/.test(text2)) throw new Error("编码数据无效");
  const raw = text2.replace(/=+$/, "");
  if (raw.length % 4 === 1 || text2.includes("=") && text2.length % 4 !== 0) throw new Error("编码数据无效");
  return raw + "=".repeat((4 - raw.length % 4) % 4);
}

// src/account.mts
var listenAgent = "ting_3.4.10.3(Android,30)";
var PUBLIC_KEY = "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCVhaR3Or7suUlwHUl2Ly36uVmboZ3+HhovogDjLgRE9CbaUokS2eqGaVFfbxAUxFThNDuXq/fBD+SdUgppmcZrIw4HMMP4AtE2qJJQH/KxPWmbXH7Lv+9CisNtPYOlvWJ/GHRqf9x3TBKjjeJ2CjuVxlPBDX63+Ecil2JR9klVawIDAQAB";
var SALT = "MOBILE-V1-PRODUCT-7D74899B338B4F348E2383970CC09991E8E8D8F2BC744EF0BEE94D76D718C089";
function digest(alg, value) {
  return createHash(alg).update(value).digest("hex");
}
function sessionHeader(c) {
  if (!validCredentials(c.token, c.device)) throw new Error("登录信息格式无效");
  return "1&_token=" + c.token + "; 1&_device=android&" + c.device + "&3.4.10; channel=and-f5; impl=com.ximalaya.ting.lite; appid=1463";
}
var SessionExpired = class extends Error {
  constructor() {
    super("账号授权已失效，请在发现页重新登录。");
  }
};
var LoginError = class extends Error {
};
var RequestFailure = class extends Error {
  constructor(detail, rejected = false) {
    super(detail);
    this.rejected = rejected;
  }
  rejected;
};
function requestFailure(error) {
  for (let i = 0; i < 4 && error instanceof Error; i++, error = error.cause) {
    if (error.name === "TimeoutError" || error.name === "AbortError") return new RequestFailure("请求超时或已取消");
  }
  return new RequestFailure("网络请求未完成");
}
function failureAt(stage, error) {
  const detail = error instanceof RequestFailure ? error.message : "请求未完成";
  return new LoginError(stage + "失败 · " + detail);
}
async function accountFetch(ctx, url, init, c) {
  const host = new URL(url).origin;
  const rewards = /^https:\/\/m\.ximalaya\.com\/lite-earn\/ting\/welfare\/rewardDuration\/ts-\d+$/u.test(url) && init.method === "POST";
  if (c ? !rewards && !["https://mobile.ximalaya.com", "https://mpaywsa.ximalaya.com"].includes(host) : host !== "https://passport.ximalaya.com") throw new Error("账号请求地址无效");
  const headers2 = new Headers(init.headers);
  if (c) headers2.set("Cookie", sessionHeader(c));
  const limit = AbortSignal.timeout(25e3);
  const signal = init.signal ? AbortSignal.any([limit, init.signal]) : limit;
  const response = await ctx.http.fetch(url, { ...init, sensitive: true, headers: headers2, redirect: "error", signal });
  if (c && response.status === 401) throw new SessionExpired();
  return response;
}
var Account = class {
  constructor(ctx, cooldown) {
    this.ctx = ctx;
    this.cooldown = cooldown;
  }
  ctx;
  cooldown;
  device = "";
  encryptedPhone = "";
  challengePhone = "";
  expires = 0;
  busy = false;
  attempts = 0;
  smsKey = "";
  pendingCredentials;
  cancelled = false;
  timer;
  cancel() {
    this.cancelled = true;
    this.clear();
  }
  check() {
    if (this.cancelled) throw new Error("操作已取消");
  }
  clear() {
    clearTimeout(this.timer);
    this.encryptedPhone = this.challengePhone = this.device = this.smsKey = "";
    this.expires = this.attempts = 0;
    this.pendingCredentials = void 0;
  }
  phoneChanged(phone) {
    if (this.challengePhone && phone !== this.challengePhone) this.clear();
  }
  armExpiry() {
    clearTimeout(this.timer);
    this.expires = Date.now() + 6e5;
    this.timer = setTimeout(() => this.clear(), 6e5);
    this.timer.unref?.();
  }
  requireChallenge() {
    this.check();
    if (Date.now() >= this.expires) throw new LoginError("验证码已过期，请重新发送");
  }
  seconds() {
    return this.cooldown.remaining(Date.now());
  }
  async request(url, data, device = "", credentials) {
    this.check();
    const headers2 = {
      "Content-Type": "application/json",
      Accept: "application/json, text/plain, */*",
      Cookie2: "$version=1",
      "User-Agent": credentials ? listenAgent : "ting_9.5.1(M2102J2SC,Android31)"
    };
    if (device) {
      headers2.Cookie = "1&_device=android&" + device + "&9.5.1;channel=and-d10;impl=com.ximalaya.ting.android;qimei36=;osversion=31;device_model=M2102J2SC;XIM=;net-mode=WIFI;manufacturer=Xiaomi;";
    }
    let response;
    try {
      response = await accountFetch(this.ctx, url, {
        headers: headers2,
        ...data ? { method: "POST", body: JSON.stringify(data) } : { method: "GET" }
      }, credentials);
    } catch (error) {
      if (error instanceof SessionExpired) throw error;
      throw requestFailure(error);
    }
    const v = await response.json().catch(() => null);
    this.check();
    const ret = v?.ret;
    if (credentials && String(ret) === "401") throw new SessionExpired();
    const code = (typeof ret === "number" || typeof ret === "string") && /^-?[0-9]{1,9}$/.test(String(ret)) ? String(ret) : null;
    if (response.status !== 200) {
      const hint = response.status === 429 ? "，请求频繁，请稍后重试" : "";
      throw new RequestFailure("HTTP " + response.status + (code && code !== "0" ? "，错误码 " + code : "") + hint);
    }
    if (!v || typeof v !== "object" || Array.isArray(v)) throw new RequestFailure("响应格式异常");
    if (ret !== void 0 && code !== "0") {
      throw new RequestFailure("服务拒绝请求（错误码 " + (code ?? "未知") + "）", true);
    }
    return v;
  }
  async nonce(device) {
    const r = await this.request("https://passport.ximalaya.com/mobile/nonce/" + Date.now(), void 0, device);
    if (typeof r.nonce !== "string" || !r.nonce || r.nonce.length > 1024) throw new RequestFailure("响应缺少有效的登录参数");
    return r.nonce;
  }
  async post(path, p, device) {
    p.signature = digest("SHA1", canonical(p).toUpperCase() + SALT);
    const r = await this.request("https://passport.ximalaya.com/" + path, p, device);
    if (r.ret === void 0) throw new RequestFailure("响应缺少结果码");
    return r;
  }
  encryptPhone(phone) {
    return publicEncrypt({
      key: createPublicKey({ key: Buffer.from(PUBLIC_KEY, "base64"), format: "der", type: "spki" }),
      padding: constants.RSA_PKCS1_PADDING
    }, Buffer.from(phone)).toString("base64");
  }
  async send(phone, cap) {
    const validField = (v) => typeof v === "string" && /^[\x21-\x7e]{1,8192}$/.test(v);
    const validTime = typeof cap.gen_time === "number" ? Number.isSafeInteger(cap.gen_time) && cap.gen_time > 0 : validField(cap.gen_time);
    if (this.busy || this.seconds() > 0 || !/^\+?[0-9]{6,18}$/.test(phone) || cap.captcha_id !== "3723312ce42a04b5c0b40e605a882037" || !validTime || ![cap.lot_number, cap.pass_token, cap.captcha_output].every(validField)) throw new LoginError("请检查手机号和验证状态");
    this.busy = true;
    let stage = "手机号加密";
    try {
      this.clear();
      this.device = randomUUID();
      this.encryptedPhone = this.encryptPhone(phone);
      stage = "获取登录参数";
      const nonce = await this.nonce(this.device);
      stage = "短信发送";
      await this.post("mobile/sms/v3/send", { mobile: this.encryptedPhone, sendType: "1", biz: "1", nonce, fdsOtp: JSON.stringify(cap) }, this.device);
      this.cooldown.sent(Date.now());
      this.challengePhone = phone;
      this.armExpiry();
    } catch (error) {
      this.cooldown.failed();
      this.clear();
      throw failureAt(stage, error);
    } finally {
      this.busy = false;
    }
  }
  async verify(code, phone) {
    if (this.busy) throw new LoginError("登录处理中");
    if (!this.challengePhone || this.challengePhone !== phone.trim()) throw new LoginError("请为当前手机号发送验证码");
    if (Date.now() >= this.expires) {
      this.clear();
      throw new LoginError("验证码已过期，请重新发送");
    }
    if (!/^[0-9]{4,8}$/.test(code)) throw new LoginError("请输入 4 至 8 位验证码");
    this.busy = true;
    let stage = "短信验证";
    try {
      if (!this.pendingCredentials && !this.smsKey) {
        if (this.attempts >= 5) throw new Error("请重新发送验证码");
        const nonce = await this.nonce(this.device);
        this.requireChallenge();
        this.attempts++;
        const r = await this.post("mobile/sms/v2/verify", { mobile: this.encryptedPhone, code, nonce }, this.device);
        this.requireChallenge();
        this.smsKey = r.bizKey || r.smsKey || "";
        if (typeof this.smsKey !== "string" || !this.smsKey || this.smsKey.length > 8192) {
          this.smsKey = "";
          throw new RequestFailure("响应缺少有效的短信验证结果");
        }
      }
      stage = "快捷登录";
      if (!this.pendingCredentials) {
        this.requireChallenge();
        const n = await this.nonce(this.device);
        this.requireChallenge();
        const login2 = await this.post("mobile/login/quick/v2", { mobile: this.encryptedPhone, smsKey: this.smsKey, nonce: n }, this.device);
        this.requireChallenge();
        const uid2 = login2.uid || login2.data?.uid;
        const token = login2.token || login2.data?.token;
        if (typeof token !== "string" || !token || typeof uid2 !== "string" && !Number.isSafeInteger(uid2) || login2.data?.uid != null && String(login2.data.uid) !== String(uid2)) {
          throw new RequestFailure("响应缺少有效的账号信息");
        }
        const c2 = { token: String(uid2) + "&" + String(token), device: this.device };
        if (!validCredentials(c2.token, c2.device)) throw new RequestFailure("返回的登录信息格式异常");
        this.encryptedPhone = this.device = this.smsKey = "";
        this.pendingCredentials = c2;
        this.armExpiry();
      }
      stage = "账号校验";
      const c = this.pendingCredentials;
      await this.quota(c);
      this.requireChallenge();
      return c;
    } catch (e) {
      if (e instanceof SessionExpired) {
        this.clear();
        throw new LoginError("账号校验失败 · 登录已失效，请重新获取验证码");
      }
      if (e instanceof LoginError) {
        this.clear();
        throw e;
      }
      if (stage === "短信验证" && this.attempts >= 5 && !this.smsKey) {
        this.clear();
        throw new LoginError("验证码尝试次数已用完，请重新发送");
      }
      if (stage === "快捷登录" && e instanceof RequestFailure && e.rejected) this.smsKey = "";
      if (this.pendingCredentials) throw new LoginError(failureAt(stage, e).message + "。可直接重试登录。");
      throw failureAt(stage, e);
    } finally {
      this.busy = false;
    }
  }
  /** 默认只查余额。只有已确认的播放台账可传入整秒数。 */
  async quota(c, seconds = 0, knownNewDevice = false) {
    if (!Number.isInteger(seconds) || seconds < 0 || seconds > 2147483647) throw new RequestFailure("听时请求无效");
    const uid2 = c.token.split("&")[0];
    const p = { deviceId: c.device, timestamp: String(Date.now()), uid: uid2 };
    const fields = ["deviceId=" + c.device, "timestamp=" + p.timestamp, "uid=" + uid2];
    if (seconds > 0) fields.push("duration=" + seconds);
    const canonical2 = fields.sort().join("&") + "&";
    const signature = digest("MD5", (canonical2 + "q35435432sadks2i3546p2ndkcaqiwurhqfebt4kn").toLowerCase());
    const body = { deviceId: c.device, timestamp: p.timestamp, signature, ...seconds ? { duration: String(seconds) } : {} };
    const r = await this.request("https://mobile.ximalaya.com/lite-mobile/audi/func/v1/" + (seconds ? "report" : "config"), body, "", c);
    let newDevice = knownNewDevice;
    if (!seconds) {
      if (!r.data?.newDevice) throw new RequestFailure("响应缺少设备状态");
      const flag2 = this.decodeQuota(r.data.newDevice);
      if (!["true", "false"].includes(flag2)) throw new RequestFailure("设备状态异常");
      newDevice = flag2 === "true";
    } else if (String(r.ret) !== "0") throw new RequestFailure("听时结算响应缺少结果码");
    if (!r.data?.availableListenDuration) {
      if (newDevice) return { newDevice: true, remaining: 0 };
      throw new RequestFailure("响应缺少听时余额");
    }
    const remaining2 = this.decodeQuota(r.data.availableListenDuration);
    if (!/^[0-9]+$/.test(remaining2) || !Number.isSafeInteger(Number(remaining2))) throw new RequestFailure("听时余额无效");
    return { newDevice, remaining: Number(remaining2) };
  }
  decodeQuota(value) {
    const cipher = createDecipheriv("aes-128-ecb", Buffer.from("jkq1hsksjxg4mf2y"), null);
    let decoded;
    try {
      decoded = Buffer.concat([cipher.update(Buffer.from(normalizedBase64(value), "base64")), cipher.final()]).toString("utf8");
    } catch {
      throw new RequestFailure("账号校验数据格式异常");
    }
    const split = decoded.lastIndexOf("|");
    const timestamp = Number(decoded.substring(split + 1));
    if (split < 0 || !Number.isSafeInteger(timestamp)) throw new RequestFailure("账号校验时间无效");
    if (Math.abs(Date.now() - timestamp) >= 18e4) throw new RequestFailure("校验时间超出 3 分钟，请检查系统时间");
    return decoded.substring(0, split);
  }
};

// src/member-store.mts
function uid(c) {
  return c.token.split("&")[0];
}
async function atomicSave(file, data, valid = () => true) {
  const tmp = file + "." + randomUUID2();
  try {
    await writeFile(tmp, JSON.stringify(data), { mode: 384, flag: "wx" });
    if (!valid()) throw new LoginError("操作已取消。");
    await rename(tmp, file);
  } finally {
    await rm(tmp, { force: true }).catch(() => {
    });
  }
}
function decode(raw) {
  const data = JSON.parse(raw);
  const legacy = data?.version === void 0;
  const accounts = legacy ? [{ ...data, ref: randomUUID2() }] : data.accounts;
  if (!legacy && data.version !== 2 || !Array.isArray(accounts)) throw new Error();
  const ids = /* @__PURE__ */ new Set(), refs = /* @__PURE__ */ new Set();
  const saved = accounts.map((item) => {
    const { token, device, ref } = item;
    if (typeof token !== "string" || typeof device !== "string" || !validCredentials(token, device) || typeof ref !== "string" || !/^[0-9a-f-]{36}$/.test(ref) || ids.has(uid(item)) || refs.has(ref)) throw new Error();
    ids.add(uid(item));
    refs.add(ref);
    return { token, device, ref };
  });
  const active = legacy ? saved[0].ref : data.active;
  if (active !== null && !refs.has(active)) throw new Error();
  return { active, accounts: saved };
}
var MemberStore = class {
  #file;
  #state = { active: null, accounts: [] };
  #session;
  #loading;
  #writing = Promise.resolve();
  unavailable = false;
  readError = false;
  expired = false;
  constructor(dir) {
    this.#file = join(dir, "member.json");
  }
  get saved() {
    return this.#state.accounts.filter((a) => a.ref !== this.#state.active);
  }
  matches(c) {
    return this.#session === c;
  }
  async current() {
    await (this.#loading ??= this.#restore());
    return this.#session;
  }
  async #restore() {
    let raw;
    try {
      raw = await readFile(this.#file, "utf8");
    } catch (error) {
      this.unavailable = error?.code !== "ENOENT";
      if (this.unavailable) this.#loading = void 0;
      return;
    }
    this.unavailable = false;
    try {
      this.#state = decode(raw);
      const active = this.#state.accounts.find((c) => c.ref === this.#state.active);
      if (active) this.#session = Object.freeze({ token: active.token, device: active.device });
    } catch {
      this.readError = true;
    }
  }
  async #save(state, valid) {
    if (!valid()) throw new LoginError("操作已取消。");
    if (!state.accounts.length) return rm(this.#file, { force: true });
    if (state.accounts.length === 1 && state.active) {
      const { token, device } = state.accounts[0];
      return atomicSave(this.#file, { token, device }, valid);
    }
    return atomicSave(this.#file, { version: 2, ...state }, valid);
  }
  #queue(work) {
    const task = this.#writing.then(work);
    this.#writing = task.catch(() => {
    });
    return task;
  }
  activate(c, valid) {
    return this.#queue(async () => {
      if (this.unavailable) throw new LoginError("本机账号暂时无法读取，请稍后刷新。");
      if (this.readError) throw new LoginError("本机账号列表无法读取，请先在账号管理中清理损坏的记录。");
      const accounts = this.#state.accounts.slice();
      const i = accounts.findIndex((a) => uid(a) === uid(c));
      const ref = accounts[i]?.ref ?? randomUUID2();
      accounts[i < 0 ? accounts.length : i] = { ref, token: c.token, device: c.device };
      const next = { accounts, active: ref };
      try {
        await this.#save(next, valid);
        if (!valid()) {
          await this.#save(this.#state, () => true);
          throw new LoginError("操作已取消。");
        }
      } catch (error) {
        if (error instanceof LoginError) throw error;
        throw new LoginError("账号校验已通过，保存登录信息失败。请检查本机存储后直接重试登录。");
      }
      this.#state = next;
      this.#session = Object.freeze({ token: c.token, device: c.device });
      this.expired = false;
    });
  }
  remove(ref) {
    return this.#queue(async () => {
      if (!this.saved.some((a) => a.ref === ref)) throw new LoginError("账号不可移除，请刷新列表。");
      const next = { ...this.#state, accounts: this.#state.accounts.filter((a) => a.ref !== ref) };
      await this.#save(next, () => true);
      this.#state = next;
    });
  }
  logout(c, expired = false) {
    if (expired && this.matches(c)) this.#session = void 0;
    return this.#queue(async () => {
      if (expired ? this.#session !== void 0 : !this.matches(c)) return;
      const next = { active: null, accounts: this.#state.accounts.filter((a) => uid(a) !== uid(c)) };
      await this.#save(next, () => true);
      this.#state = next;
      this.#session = void 0;
      this.expired = expired;
    });
  }
  clearDamaged() {
    return this.#queue(async () => {
      if (!this.readError || this.#session) throw new LoginError("账号状态已更新，请刷新。");
      await rm(this.#file, { force: true });
      this.#state = { active: null, accounts: [] };
      this.readError = false;
    });
  }
};

// src/usage-ledger.mts
import { readFile as readFile2 } from "node:fs/promises";
import { createHash as createHash2, randomUUID as randomUUID3 } from "node:crypto";
import { join as join2 } from "node:path";
var uncertain = "扣时结果待核对，请检查官方听时余额。不会重复扣时。";
var insufficient = "可用听时已用完，请检查官方听时余额。";
var invalid = "播放会话已变化，请重新打开专辑。";
var MeterError = class extends Error {
};
function remaining(q, debt) {
  return q.newDevice || q.remaining > 72e3 ? null : Math.max(0, q.remaining * 1e3 - debt);
}
function stopped(message) {
  return { status: "stop", message, remainingMs: null };
}
async function restore(file) {
  let journal;
  try {
    journal = JSON.parse(await readFile2(file, "utf8"));
  } catch (error) {
    if (error?.code === "ENOENT") return { debtMs: 0, pending: 0, before: 0 };
    throw new MeterError("听时记录无法读取，请先核对本机记录。");
  }
  if (!journal || ![journal.debtMs, journal.pending, journal.before].every((n) => Number.isSafeInteger(n) && n >= 0) || journal.pending * 1e3 > journal.debtMs) throw new MeterError("听时记录异常，已停止结算。");
  return journal;
}
var UsageLedger = class {
  constructor(ctx, matches) {
    this.ctx = ctx;
    this.matches = matches;
    this.#account = new Account(ctx, new SmsCooldown());
  }
  ctx;
  matches;
  #account;
  #offered;
  #active;
  #queue = Promise.resolve();
  balance(c) {
    return this.#account.quota(c);
  }
  #file(c) {
    const key = createHash2("sha256").update(uid(c)).digest("hex");
    return join2(this.ctx.dataDir, "usage-" + key + ".json");
  }
  // A credit must never change the balance while a debit is awaiting reconciliation.
  // Share the playback queue, including the window between the report and the journal write.
  credit(c, change) {
    const job = this.#queue.then(async () => {
      if ((await restore(this.#file(c))).pending) throw new MeterError(uncertain);
      const quota = await change();
      if (quota && this.#active && uid(this.#active.credentials) === uid(c)) this.#active.quota = quota;
      return quota;
    });
    this.#queue = job.then(() => {
    }, () => {
    });
    return job;
  }
  // Identity changes invalidate unopened offers. A confirmed session keeps
  // its original binding only until the player closes and settles it.
  discardOffer() {
    this.#offered = void 0;
  }
  offer(credentials, album, session, quota) {
    const existing = this.#active ?? this.#offered;
    const same = existing?.credentials === credentials && existing.session === session && existing.album === album;
    if (!same && this.#active) throw new MeterError(invalid);
    const scope = same ? existing.scope : randomUUID3();
    if (!this.#active) this.#offered = { credentials, album, session, scope, quota };
    return { scope, remainingMs: remaining(quota, 0), notice: quota.newDevice ? "当前为新设备，听时待结算。" : "当前听时余额为 " + quota.remaining + " 秒。" + (quota.remaining > 72e3 ? "当前为免扣时段，结算时将重新核对余额。" : "") };
  }
  handle(event) {
    const job = this.#queue.then(() => this.#apply(event));
    this.#queue = job.then(() => {
    }, () => {
    });
    return job.catch((error) => stopped(error instanceof MeterError ? error.message : "听时记录或结算失败，请检查网络和本机存储。"));
  }
  async #apply(e) {
    const binding = this.#active ?? this.#offered;
    if (!binding || e.session !== binding.session || e.scope !== binding.scope) return stopped(invalid);
    let a = this.#active;
    if (e.action === "open") {
      if (a || e.playedMs !== 0 || !this.matches(binding.credentials)) return stopped(invalid);
      const file = this.#file(binding.credentials);
      const journal = await restore(file);
      const quota = await this.balance(binding.credentials);
      if (journal.pending) {
        if (quota.remaining !== journal.before - journal.pending) throw new MeterError(uncertain);
        journal.debtMs -= journal.pending * 1e3;
        journal.pending = journal.before = 0;
        await atomicSave(file, journal);
      }
      if (!this.matches(binding.credentials)) return stopped(invalid);
      a = { ...binding, quota, file, journal, playedMs: 0 };
      await this.#settle(a);
      if (!this.matches(a.credentials)) return stopped(invalid);
      if (remaining(a.quota, a.journal.debtMs) === 0) return stopped(insufficient);
      this.#active = a;
      this.discardOffer();
    } else {
      if (!a || !Number.isSafeInteger(e.playedMs) || e.playedMs < a.playedMs) return stopped(invalid);
      try {
        if (a.journal.pending) throw new MeterError(uncertain);
        const delta = e.playedMs - a.playedMs;
        const available = remaining(a.quota, a.journal.debtMs);
        a.journal.debtMs += available === null ? delta : Math.min(delta, available);
        a.playedMs = e.playedMs;
        if (delta) await atomicSave(a.file, a.journal);
        if (e.action === "settle" || e.action === "close") await this.#settle(a);
      } finally {
        if (e.action === "close") {
          this.#active = void 0;
          this.#offered = void 0;
        }
      }
      if (e.action !== "close" && !this.matches(a.credentials)) return stopped(invalid);
    }
    const remainingMs = remaining(a.quota, a.journal.debtMs);
    return remainingMs === 0 && e.action !== "close" ? stopped(insufficient) : { status: "ok", remainingMs, message: null };
  }
  async #settle(a) {
    const j = a.journal;
    if (j.pending) throw new MeterError(uncertain);
    const seconds = Math.floor(j.debtMs / 1e3);
    if (!seconds) return;
    const current = await this.balance(a.credentials);
    if (current.remaining > 72e3) {
      a.quota = current;
    } else {
      if (!current.newDevice && seconds > current.remaining) throw new MeterError(insufficient);
      j.pending = seconds;
      j.before = current.remaining;
      await atomicSave(a.file, j);
      try {
        a.quota = await this.#account.quota(a.credentials, seconds, current.newDevice);
      } catch {
        throw new MeterError(uncertain);
      }
    }
    const next = { debtMs: j.debtMs - seconds * 1e3, pending: 0, before: 0 };
    await atomicSave(a.file, next);
    a.journal = next;
  }
};

// src/listening-rewards.mts
import { createHash as createHash4, randomUUID as randomUUID5 } from "node:crypto";
import { readFile as readFile3 } from "node:fs/promises";
import { join as join4 } from "node:path";

// src/audio-crypto.mts
import { createHash as createHash3, createCipheriv, createDecipheriv as createDecipheriv2, randomUUID as randomUUID4 } from "node:crypto";
var bytes = (value) => Buffer.from(value);
var hexBytes = (value) => Buffer.from(value, "hex");
var hash = (name, data) => createHash3(name).update(data).digest();
var join3 = (parts) => Buffer.concat(parts);
var AudioCrypto = class {
  async cipher(data, encrypt, keyBytes) {
    const key = keyBytes ?? hexBytes("bf56792c145e706d1dd26c04feba6a8c");
    const c = encrypt ? createCipheriv("aes-128-ecb", key, null) : createDecipheriv2("aes-128-ecb", key, null);
    return Buffer.concat([c.update(data), c.final()]);
  }
  async encrypt(text2) {
    const raw = Buffer.from(await this.cipher(bytes(text2), true)).toString("base64").replaceAll("+", "-").replaceAll("/", "_");
    let result = "";
    for (let i = 0; i < raw.length; i += 76) result += raw.substring(i, i + 76) + "\n";
    return result;
  }
  async decrypt(text2) {
    if (text2.length > 4194304) throw new Error("响应过大");
    const raw = Buffer.from(normalizedBase64(text2), "base64");
    return new TextDecoder().decode(await this.cipher(raw, false));
  }
  async paidFilename(text2) {
    if (text2.length > 16384 || !/^[A-Za-z0-9+/_-]+={0,2}$/.test(text2)) throw new Error("音源信息无效");
    const raw = Buffer.from(normalizedBase64(text2), "base64");
    return new TextDecoder().decode(await this.cipher(raw, false, hexBytes("6130516e6a54614139596963526a3748"))).trim();
  }
  async ticket(c, attributes) {
    const uid2 = c.token.split("&")[0];
    const identity = hash("MD5", bytes(uid2 + "|" + c.device));
    const random = hexBytes(randomUUID4().replaceAll("-", ""));
    const t = Math.floor(Date.now() / 1e3);
    const stamp = new Uint8Array([t >>> 24 & 255, t >>> 16 & 255, t >>> 8 & 255, t & 255]);
    const xor = new Uint8Array(16);
    for (let i = 0; i < 16; i++) xor[i] = random[i] ^ identity[i];
    const payload = join3([stamp, identity, xor]);
    const suffix = bytes("com.ximalaya.ting.lite!1.3.24!3.4.10.3!" + (attributes ?? "b=lite&s=lite_track_play_url&&u=" + uid2));
    const material = hexBytes("b0b1a8ac34e66efa95c7f4157cf8b6ba33dfc2075e41fb964f2e12dcaa");
    const digest2 = hash("SHA256", join3([payload, bytes("TAC"), material, suffix]));
    return "TAC" + join3([payload, digest2, suffix]).toString("base64url");
  }
};

// src/listening-rewards.mts
var automaticSummary = "每 5 分钟检查，低于 2 小时尝试补至 4 小时";
var automaticRule = automaticSummary + "\n仅在前台对所有已保存账号生效。领取结果不明时，暂停该账号的领取。";
function quotaLabel(seconds) {
  const hours = Math.floor(seconds / 3600), minutes = Math.floor(seconds % 3600 / 60), rest = seconds % 60;
  const parts = [];
  if (hours) parts.push(hours + " 小时");
  if (minutes) parts.push(minutes + (rest ? " 分" : " 分钟"));
  if (rest || !parts.length) parts.push(rest + " 秒");
  return parts.join(" ");
}
async function flag(file, damaged) {
  try {
    const value = JSON.parse(await readFile3(file, "utf8"));
    return typeof value === "boolean" ? value : damaged;
  } catch (error) {
    return error?.code === "ENOENT" ? false : damaged;
  }
}
var ListeningRewards = class {
  constructor(ctx, ledger) {
    this.ctx = ctx;
    this.ledger = ledger;
    this.#settings = join4(ctx.dataDir, "listen-automatic.json");
  }
  ctx;
  ledger;
  #settings;
  #bindings = /* @__PURE__ */ new WeakMap();
  #busy = false;
  #generation = 0;
  #lastCheck;
  #file(c) {
    const key = createHash4("sha256").update(uid(c)).digest("hex");
    return join4(this.ctx.dataDir, "listen-claim-" + key + ".json");
  }
  automatic() {
    return flag(this.#settings, false);
  }
  paused(c) {
    return flag(this.#file(c), true);
  }
  async actions(c) {
    const ref = this.#bindings.get(c) ?? randomUUID5();
    this.#bindings.set(c, ref);
    const button = (id, label, description, submitLabel) => ({ type: "formDialog", id: "listen-" + id + "-" + ref, label, title: label, description, fields: [], requestLabel: null, submitLabel });
    const query = { ...button("query", "查询余额", "查询当前账号的听时余额。", "查询"), direct: true };
    const paused = await this.paused(c);
    const items = [paused ? button("resume", "核对后恢复领取", "请确认已在喜马拉雅 App 核对上次领取结果和余额。恢复后不会重发上次请求。", "已核对，恢复领取") : button("claim", "领取听时", "为当前账号领取一次听时？", "领取一次")];
    if (this.ctx.dialog?.accountForeground) {
      const on = await this.automatic();
      items.push({
        ...button(on ? "off" : "on", "自动领取听时", on ? automaticSummary : automaticRule, on ? "关闭" : "开启"),
        title: on ? "关闭自动领取听时" : "开启自动领取听时",
        toggleValue: on,
        ...on ? { direct: true } : {}
      });
    }
    const explanation = this.ctx.dialog?.accountForeground ? "自动领取听时\n" + automaticRule : "更新 MgRead 后可开启自动领取。";
    return { query, paused, items, explanation };
  }
  async submit(id, c, allowed) {
    const ref = this.#bindings.get(c);
    const stale = new LoginError("当前账号或设置已变化，请刷新后重试。");
    if (!ref || !allowed()) throw stale;
    if (id === "listen-query-" + ref) {
      const q = await this.ledger.balance(c);
      if (!allowed()) throw stale;
      return "听时余额 " + quotaLabel(q.remaining);
    }
    if (id === "listen-resume-" + ref) {
      await this.resume(c);
      return "已恢复领取。";
    }
    if (id === "listen-claim-" + ref) {
      const q = await this.once(c, allowed);
      if (!q || !allowed()) throw stale;
      return "领取成功，听时余额 " + quotaLabel(q.remaining);
    }
    const on = await this.automatic();
    if (!this.ctx.dialog?.accountForeground || id !== "listen-" + (on ? "off" : "on") + "-" + ref || !allowed()) throw stale;
    await this.setAutomatic(!on);
    return on ? "已关闭自动领取听时。" : "已开启自动领取听时。";
  }
  async setAutomatic(enabled) {
    this.#generation++;
    await atomicSave(this.#settings, enabled);
    this.#lastCheck = void 0;
  }
  async resume(c) {
    if (this.#busy) throw new LoginError("正在检查听时，请稍后再试。");
    await atomicSave(this.#file(c), false);
  }
  async once(c, allowed) {
    if (this.#busy) throw new LoginError("正在检查听时，请稍后再试。");
    this.#busy = true;
    try {
      return await this.#claim(c, allowed);
    } finally {
      this.#busy = false;
    }
  }
  async #claim(c, allowed, signal) {
    return this.ledger.credit(c, async () => {
      if (!allowed()) return;
      if (await this.paused(c)) throw new LoginError("领取已暂停，请先核对官方余额。");
      if (signal && (await this.ledger.balance(c)).remaining >= 14400) return;
      const id = uid(c);
      if (!/^[1-9][0-9]{0,19}$/u.test(id) || !allowed()) return;
      const requestId = randomUUID5(), ts = Date.now();
      const signature = createHash4("md5").update(requestId + "&" + id + "&" + ts + "&0ab3443b71834b33be675af744d76ef0aaa74cd2b60c4b67").digest("hex");
      const ticket = await new AudioCrypto().ticket(c, "b=lite&s=lite_time_reward&u=" + id);
      if (!allowed()) return;
      const file = this.#file(c);
      await atomicSave(file, true);
      if (!allowed()) {
        await atomicSave(file, false);
        return;
      }
      const response = await accountFetch(this.ctx, "https://m.ximalaya.com/lite-earn/ting/welfare/rewardDuration/ts-" + ts, {
        method: "POST",
        headers: { "Content-Type": "application/json", "User-Agent": listenAgent },
        body: '{"requestId":' + JSON.stringify(requestId) + ',"uid":' + id + ',"ts":' + ts + ',"signature":' + JSON.stringify(signature) + ',"ticket":' + JSON.stringify(ticket) + "}",
        ...signal ? { signal } : {}
      }, c);
      if (response.status !== 200 || (await response.json())?.data?.success !== true) {
        throw new LoginError("领取结果待核对，请先查看官方余额。");
      }
      const quota = await this.ledger.balance(c);
      await atomicSave(file, false);
      return quota;
    });
  }
  async foreground(accounts, saved, signal) {
    const generation = this.#generation;
    const allowed = () => !signal.aborted && generation === this.#generation;
    if (!await this.automatic() || this.#busy || !allowed()) return;
    const now = Date.now();
    if (this.#lastCheck !== void 0 && now >= this.#lastCheck && now - this.#lastCheck < 3e5) return;
    this.#lastCheck = now;
    this.#busy = true;
    try {
      for (const c of accounts) {
        if (!allowed()) break;
        const valid = () => allowed() && saved(c);
        try {
          if (!valid() || await this.paused(c)) continue;
          let quota = await this.ledger.balance(c);
          if (quota.remaining >= 7200) continue;
          for (let i = 0; i < 64 && valid() && quota.remaining < 14400; i++) {
            const next = await this.#claim(c, valid, signal);
            if (!next || next.remaining <= quota.remaining) break;
            quota = next;
          }
        } catch {
        }
      }
    } finally {
      this.#busy = false;
    }
  }
};

// src/captcha.mts
var captchaHtml = String.raw`<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="no-referrer">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' https://*.geetest.com https://*.geevisit.com https://*.gsensebot.com; connect-src 'self' https://*.geetest.com https://*.geevisit.com https://*.gsensebot.com; img-src data: blob: https://*.geetest.com https://*.geevisit.com https://*.gsensebot.com; style-src 'unsafe-inline' https://*.geetest.com; font-src data: https://*.geetest.com; frame-src https://*.geetest.com https://*.geevisit.com https://*.gsensebot.com; object-src 'none'; base-uri 'none'; form-action 'none'">
<style>
body{font:16px sans-serif;text-align:center;padding:20px;color:#555;background:#fafafa}
button{font:inherit;padding:12px 24px;border:0;border-radius:24px;color:white;background:#2675c8}
@media(prefers-color-scheme:dark){body{color:#eee;background:#292a2d}}
</style>
</head>
<body>
<p id="status" role="status">正在加载安全验证…</p><button id="verify" hidden>开始验证</button>
<script>
(function(){
  var status=document.getElementById('status'), button=document.getElementById('verify');
  var id='3723312ce42a04b5c0b40e605a882037', failed=false, ready=false;
  function fail(){
    if(failed)return;
    failed=true; status.textContent='安全验证加载失败，请关闭后重试'; button.hidden=true;
    if(window===window.top)mgreadDialog.fail();
  }
  function start(){
    if(typeof initGeetest4!=='function'){fail();return;}
    try {
      initGeetest4({captchaId:id,product:'bind',language:'zho',protocol:'https://',offlineCb:fail,onError:fail},function(c){
        c.onReady(function(){
          ready=true; status.textContent='请完成安全验证'; button.hidden=false;
          button.onclick=function(){c.showCaptcha();}; c.showCaptcha();
        }).onSuccess(function(){
          var v=c.getValidate(); if(!v){fail();return;}
          var result={captcha_id:id};
          ['lot_number','pass_token','gen_time','captcha_output'].forEach(function(k){result[k]=v[k];});
          if(window===window.top)mgreadDialog.complete(result);
        }).onError(fail).onClose(function(){if(ready && window===window.top)mgreadDialog.cancel();});
      });
    } catch(e){fail();}
  }
  var script=document.createElement('script');
  script.src='https://static.geetest.com/v4/gt4.js';
  script.onload=start; script.onerror=fail; document.head.appendChild(script);
  setTimeout(function(){if(!ready)fail();},20000);
})();
</script>
</body>
</html>`;

// src/member.mts
var login = {
  type: "formDialog",
  id: "member-login",
  label: "短信登录",
  title: "登录喜马拉雅",
  description: "通过安全验证后发送短信。登录信息保存在本机，退出时删除。",
  fields: [
    { id: "phone", kind: "phone", label: "手机号", maxLength: 19 },
    { id: "code", kind: "code", label: "短信验证码", maxLength: 8 }
  ],
  requestLabel: "获取验证码",
  submitLabel: "登录"
};
var logout = {
  type: "formDialog",
  id: "member-logout",
  label: "退出登录",
  title: "退出喜马拉雅",
  description: "删除本机当前账号的登录凭据。其他已保存账号会保留。",
  fields: [],
  requestLabel: null,
  submitLabel: "退出登录"
};
var cookieLogin = {
  type: "formDialog",
  id: "member-cookie",
  label: "Cookie 登录",
  title: "用 Cookie 登录喜马拉雅",
  description: "仅粘贴本人账号的 1&_token 和 1&_device 两项，用分号分隔。校验成功后在本机保存账号和设备信息，原始 Cookie 不保存。",
  fields: [{ id: "cookie", kind: "password", label: "账号 Cookie", maxLength: 1024 }],
  requestLabel: null,
  submitLabel: "验证并登录"
};
function cookieCredentials(value) {
  const tokens = [...value.matchAll(/(?:^|[;\s])1&_token=([^;\s]+)/g)];
  const devices = [...value.matchAll(/(?:^|[;\s])1&_device=android&([^&;\s]+)&/g)];
  const token = tokens[0]?.[1], device = devices[0]?.[1];
  if (tokens.length !== 1 || devices.length !== 1 || !token || !device || !validCredentials(token, device)) {
    throw new LoginError("请检查 Cookie 中的账号和设备信息，且只粘贴一个账号。");
  }
  return { token, device };
}
function confirm(id, label, description, submitLabel) {
  return { type: "formDialog", id, label, title: label, description, fields: [], requestLabel: null, submitLabel };
}
var retry = confirm("member-retry", "重新读取账号", "本机账号暂时无法读取，已保留登录记录。请稍后重试。", "重试");
var reset = confirm(
  "member-reset",
  "清理损坏的账号记录",
  "清理后将删除本机保存的全部喜马拉雅登录凭据。请先确认文件无法恢复。",
  "删除记录"
);
var Member = class {
  constructor(ctx) {
    this.ctx = ctx;
    this.#store = new MemberStore(ctx.dataDir);
    this.usage = new UsageLedger(ctx, (c) => this.matches(c));
    this.rewards = new ListeningRewards(ctx, this.usage);
  }
  ctx;
  #store;
  #challenge;
  #revision = 0;
  #cooldown = new SmsCooldown();
  #busy = false;
  usage;
  rewards;
  async foreground(signal) {
    const current = await this.current();
    if (!current || !this.ctx.dialog?.accountForeground || this.#busy || signal.aborted) return;
    await this.rewards.foreground([current, ...this.#store.saved], (c) => this.matches(current) && (c === current || this.#store.saved.some((saved) => saved === c)), signal);
  }
  async current() {
    return this.ctx.dialog ? this.#store.current() : void 0;
  }
  get retryForm() {
    return this.#store.unavailable ? retry : void 0;
  }
  matches(c) {
    return this.#store.matches(c);
  }
  cookieForm() {
    return { ...cookieLogin, fields: cookieLogin.fields.map((field) => ({ ...field, maxLength: this.ctx.dialog?.maxPasswordLength ?? 1024 })) };
  }
  async expire(c) {
    if (!this.matches(c)) return;
    this.usage.discardOffer();
    await this.#store.logout(c, true).catch(() => {
      this.#store.readError = true;
    });
  }
  async management() {
    const current = await this.current();
    const children = [];
    let subtitle = null;
    if (this.retryForm) children.push(this.retryForm);
    else if (this.#store.readError) children.push(reset);
    else if (this.ctx.dialog) {
      const saved = this.#store.saved;
      subtitle = saved.length ? "添加、切换或移除账号" : current ? "添加账号或退出登录" : "短信或 Cookie 登录";
      children.push(
        current ? { ...login, label: "用短信添加账号" } : login,
        current ? { ...this.cookieForm(), label: "用 Cookie 添加账号" } : this.cookieForm()
      );
      for (const [i, account2] of saved.entries()) {
        const name = "账号 " + (i + 1) + " · 尾号 " + uid(account2).slice(-4);
        children.push(
          confirm("member-switch-" + account2.ref, "切换到" + name, "验证成功后切换。当前账号的登录信息会保留。", "切换"),
          confirm("member-remove-" + account2.ref, "移除" + name, "仅删除该账号在本机的登录信息。", "移除")
        );
      }
      if (current) children.push({ ...logout, label: "退出当前账号" });
    }
    return { type: "section", id: "account-list", title: "账号管理", icon: "system", subtitle, children };
  }
  async discovery() {
    if (!this.ctx.dialog) return [];
    const current = await this.current();
    const entry = {
      type: "categoryCollection",
      id: "account-management",
      layout: "chips",
      categories: [{ id: "accounts", title: current ? "会员中心" : "已保存的账号", target: "member-accounts", icon: "star", count: null, url: null }]
    };
    if (current) return [entry];
    if (this.retryForm) return [this.retryForm];
    if (this.#store.readError) return [reset];
    const children = [login, this.cookieForm()];
    if (this.#store.saved.length) children.push(entry);
    return [{
      type: "section",
      id: "account-sign-in",
      title: "登录喜马拉雅",
      icon: "star",
      subtitle: this.#store.expired ? "登录已失效，请重新登录。" : null,
      children
    }];
  }
  async components() {
    if (!this.ctx.dialog) return [];
    const c = await this.current();
    if (this.retryForm) return [this.retryForm];
    if (c) {
      const suffix = uid(c).slice(-4);
      return [{
        type: "profileCard",
        id: "member",
        name: "喜马拉雅账号",
        badge: "已登录",
        avatarUrl: null,
        subtitle: "账号尾号 " + suffix,
        details: [{ label: "账号尾号", value: suffix }]
      }, logout];
    }
    if (this.#store.readError) return [reset];
    return [this.#store.expired ? { ...login, title: "重新登录喜马拉雅", description: "登录已失效。" + login.description } : login];
  }
  cancel() {
    this.#revision++;
    this.#challenge?.cancel();
    this.#challenge = void 0;
  }
  async act(input) {
    const { id, action, values } = input;
    const reply = (state, message, retryAfterSeconds = 0) => ({ state, message, retryAfterSeconds });
    if (action === "cancel") {
      this.cancel();
      return reply("done", "已取消");
    }
    if (this.#busy) return reply("error", "请等待上次操作结束。");
    this.#busy = true;
    try {
      const revision = this.#revision;
      const current = await this.current();
      if (revision !== this.#revision) return reply("done", "已取消");
      if (!this.ctx.dialog) return reply("error", "请更新应用后重试。");
      if (this.retryForm) return reply("error", this.retryForm.description);
      if (id === retry.id && action === "submit") return reply("done", "已重新读取本机账号。");
      if (this.#store.readError && id !== reset.id) return reply("error", "本机账号记录损坏，请先清理后重新登录。");
      if (id !== login.id) {
        if (action !== "submit") return reply("error", "操作无效。");
        if (id.startsWith("listen-")) {
          if (!current) return reply("error", "请先登录。");
          try {
            const message = await this.rewards.submit(id, current, () => revision === this.#revision && this.matches(current));
            return reply("done", message);
          } catch (error) {
            if (error instanceof LoginError) return reply("error", error.message);
            if (error instanceof SessionExpired) {
              await this.expire(current);
              return reply("error", error.message);
            }
            if (await this.rewards.paused(current)) return reply("error", "领取已暂停，请先在官方 App 核对余额，刷新后可恢复领取。");
            return reply("error", "听时操作未完成，请先核对余额和扣时记录。");
          }
        }
        this.#challenge?.cancel();
        this.#challenge = void 0;
        if (id === "member-reset") {
          await this.#store.clearDamaged();
          return reply("done", "已清理账号记录");
        }
        if (id === logout.id) {
          if (current) await this.#store.logout(current);
          this.usage.discardOffer();
          return { ...reply("done", "已退出喜马拉雅"), accountChanged: true };
        }
        const saved = this.#store.saved.find((a) => id === "member-switch-" + a.ref || id === "member-remove-" + a.ref);
        if (saved && id.startsWith("member-remove-")) {
          await this.#store.remove(saved.ref);
          return reply("done", "已移除保存的账号");
        }
        const c2 = id === cookieLogin.id ? cookieCredentials(values.cookie?.trim() ?? "") : saved;
        if (!c2) return reply("error", "该账号不可用，请刷新列表。");
        try {
          await new Account(this.ctx, this.#cooldown).quota(c2);
        } catch (error) {
          return reply("error", error instanceof SessionExpired ? "账号授权已失效，请重新登录。" : "账号校验失败，请检查登录信息和网络。");
        }
        await this.#store.activate(c2, () => revision === this.#revision);
        this.usage.discardOffer();
        return { ...reply("done", saved ? "已切换账号" : "已登录喜马拉雅"), accountChanged: true };
      }
      const phone = values.phone?.trim() ?? "";
      this.#challenge?.phoneChanged(phone);
      if (!/^\+?[0-9]{6,18}$/u.test(phone)) return reply("error", "请检查手机号。");
      const pending = this.#challenge ??= new Account(this.ctx, this.#cooldown);
      if (action === "request") {
        const wait = pending.seconds();
        if (wait > 0) return reply("error", "请稍后再获取验证码。", wait);
        let result;
        try {
          result = await this.ctx.dialog.openWebView({ title: "喜马拉雅安全验证", html: captchaHtml, timeoutMs: 12e4 });
        } catch {
          return reply("error", "安全验证加载失败或已超时，请重试。");
        }
        if (!result || pending !== this.#challenge) return reply("stay", "已取消安全验证。");
        const { captcha_id, lot_number, pass_token, gen_time, captcha_output } = result;
        await pending.send(phone, { captcha_id, lot_number, pass_token, gen_time, captcha_output });
        return reply("stay", "验证码已发送，请在 10 分钟内输入。", pending.seconds());
      }
      if (action !== "submit") return reply("error", "操作无效。");
      const c = await pending.verify(values.code?.trim() ?? "", phone);
      await this.#store.activate(c, () => pending === this.#challenge);
      this.usage.discardOffer();
      this.cancel();
      return { ...reply("done", "已登录喜马拉雅"), accountChanged: true };
    } catch (error) {
      return reply("error", error instanceof LoginError ? error.message : "操作失败，请检查网络和本机存储后重试。", this.#cooldown.remaining(Date.now()));
    } finally {
      this.#busy = false;
    }
  }
};

// src/audio-policy.mts
function audioFlag(value) {
  if (value === true || value === 1 || value === "1" || value === "true") return true;
  if (value === false || value === 0 || value === "0" || value === "false") return false;
  return void 0;
}
function audioFailure(status, ret = 0) {
  if (status === 401 || ret === 401) return "账号授权已失效";
  if (status === 403 || ret === 5 || ret === 403 || ret === 726) return "需要有权限的账号才能播放";
  if (ret === 924) return "该内容已下架";
  return "音频授权失败";
}
function audioMatches(r, track, album) {
  if (!/^[1-9][0-9]{0,18}$/.test(track) || !/^[1-9][0-9]{0,18}$/.test(album)) return false;
  const ids = [r.trackId, r.track_id];
  let hasId = false;
  for (const id of ids) {
    if (id != null) {
      hasId = true;
      if (!sameId(id, track)) return false;
    }
  }
  if (!hasId && !sameId(r.id, track)) return false;
  const albums2 = [r.albumId, r.album_id];
  let hasAlbum = false;
  for (const id of albums2) {
    if (id != null) {
      hasAlbum = true;
      if (!sameId(id, album)) return false;
    }
  }
  return hasAlbum;
}
function sameId(value, id) {
  return value === id || Number.isSafeInteger(value) && String(value) === id;
}
function audioAccess(r) {
  const previews = [r.isPreview, r.is_preview, r.isTrial, r.is_trial, r.isSample, r.is_sample];
  for (const flag2 of previews) {
    if (flag2 != null && audioFlag(flag2) !== false) return "denied";
  }
  const pairs = [[r.isPaid, r.is_paid], [r.isAuthorized, r.is_authorized], [r.isFree, r.is_free]];
  for (const pair of pairs) {
    let value;
    for (const flag2 of pair) {
      if (flag2 == null) continue;
      const parsed = audioFlag(flag2);
      if (parsed === void 0 || value !== void 0 && value !== parsed) return "denied";
      value = parsed;
    }
  }
  const paid = audioFlag(r.isPaid ?? r.is_paid);
  const authorized = audioFlag(r.isAuthorized ?? r.is_authorized);
  const free = audioFlag(r.isFree ?? r.is_free);
  if (authorized === true || free === true || paid === false && authorized !== false && free !== false) return "full";
  return "quota";
}
function isPublicTrack(track) {
  if (audioFlag(track.isPublic) !== true || audioFlag(track.isNoCopyright) === true || audioFlag(track.isDeleted) === true || audioAccess(track) === "denied") return false;
  const paid = audioFlag(track.isPaid ?? track.is_paid);
  return paid === false || paid === true && audioFlag(track.isFree ?? track.is_free) === true && audioFlag(track.isAuthorized ?? track.is_authorized) === true;
}

// src/api.mts
var web = "https://www.ximalaya.com/";
var mobile = "https://mobile.ximalaya.com/mobile/";
var headers = { Referer: web };
var mobileGetHeaders = { ...headers, "User-Agent": "Mozilla/5.0" };
var context;
var member;
async function activate(ctx) {
  member?.cancel();
  context = ctx;
  member = new Member(ctx);
}
function row(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("喜马拉雅响应格式异常");
  return value;
}
function rows(value) {
  if (!Array.isArray(value)) throw new Error("喜马拉雅列表缺失");
  return value.map(row);
}
function text(value) {
  return typeof value === "string" ? value.trim() || null : null;
}
function nativeId(value) {
  if (typeof value === "number" && !Number.isSafeInteger(value)) return null;
  if (typeof value !== "number" && typeof value !== "string") return null;
  return /^[1-9]\d{0,18}$/u.test(String(value)) ? String(value) : null;
}
function count(value) {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0 ? value : null;
}
function date(value) {
  const ms = count(value);
  return ms !== null && ms > 0 && ms <= 864e13 ? new Date(ms).toISOString() : null;
}
function blocked(message) {
  return context.errors.raise({ code: "source_access_blocked", message });
}
async function request(endpoint, params) {
  const url = new URL(endpoint);
  for (const [key, value] of Object.entries(params)) url.searchParams.set(key, String(value));
  const session = endpoint.startsWith(mobile + "v1/album/") ? await member.current() : void 0;
  const init = { headers: { ...session ? mobileGetHeaders : headers, Accept: "application/json" } };
  const response = session ? await accountFetch(context, url.href, init, session).catch(async (error) => {
    if (error instanceof SessionExpired) {
      await member.expire(session);
      blocked(error.message);
    }
    throw new Error("喜马拉雅账号请求失败，请稍后重试。");
  }) : await context.http.fetch(url.href, init);
  const isTrack = endpoint.startsWith(mobile + "track/");
  if (isTrack && (response.status === 401 || response.status === 403)) blocked(audioFailure(response.status));
  if (response.status === 401 || response.status === 403 || response.status === 429) {
    blocked("喜马拉雅暂时限制了访问，请稍后重试。");
  }
  if (!response.ok) throw new Error("喜马拉雅请求失败");
  const result = row(await response.json());
  if (session && Number(result.ret) === 401) {
    await member.expire(session);
    blocked(new SessionExpired().message);
  }
  if (isTrack && typeof result.ret === "number" && result.ret !== 0) {
    const message = audioFailure(response.status, result.ret);
    if ([401, 403, 5, 726, 924].includes(result.ret)) blocked(message);
    return context.errors.raise({ code: "source_media_resolution_failed", message });
  }
  const isMobile = endpoint.startsWith(mobile);
  if (result.ret !== (isMobile ? 0 : 200)) throw new Error("喜马拉雅未返回有效数据");
  return isMobile ? result : row(result.data);
}
function resourceUrl(value) {
  const raw = text(value);
  if (!raw || !URL.canParse(raw, "https://imagev2.xmcdn.com/")) return null;
  const url = new URL(raw, "https://imagev2.xmcdn.com/");
  if (!["http:", "https:"].includes(url.protocol) || url.username || url.password || url.port || url.hash) return null;
  url.protocol = "https:";
  return url;
}
var cdnPath = /^\/(?:storages|group\d+)\/.+/u;
function cover(value) {
  const url = resourceUrl(value);
  if (!url || !/^(?:image(?:v?\d+)?|fdfs)\.xmcdn\.com$/u.test(url.hostname) || !cdnPath.test(url.pathname)) return null;
  if (!/\.(?:jpe?g|png|webp|gif)(?:!.*)?$/iu.test(url.pathname)) return null;
  return context.resource.proxy({ kind: "image", url: url.href, headers });
}
function audio(url) {
  if (!url) return context.errors.raise({ code: "source_media_resolution_failed", message: "该单集暂时没有可用的完整音频。" });
  return {
    url: context.resource.proxy({ kind: "audio", url: url.href, headers }),
    resourceType: "audio",
    resourcePolicy: "sessionOnly",
    headers,
    expiresAt: null,
    mimeType: /\.mp3$/iu.test(url.pathname) ? "audio/mpeg" : /\.m4a$/iu.test(url.pathname) ? "audio/mp4" : /\.aac$/iu.test(url.pathname) ? "audio/aac" : null
  };
}

// src/member-center.mts
async function profile(c) {
  const uid2 = c.token.split("&")[0];
  try {
    const url = "https://mobile.ximalaya.com/fmobile-user/homePage/ts-" + Date.now() + "?device=android&uid=" + uid2;
    const response = await accountFetch(member.ctx, url, { method: "GET", headers: mobileGetHeaders }, c);
    if (!response.ok) return null;
    const r = row(await response.json());
    if (Number(r.ret) === 401) throw new SessionExpired();
    if (r.ret !== 0 || String(r.uid) !== uid2 || !member.matches(c)) return null;
    return {
      name: text(r.nickname)?.slice(0, 80) ?? "喜马拉雅账号",
      avatarUrl: cover(r.mobileMiddleLogo ?? r.mobileLargeLogo ?? r.mobileSmallLogo)
    };
  } catch (error) {
    if (error instanceof SessionExpired) await member.expire(c);
    return null;
  }
}
var profiles = /* @__PURE__ */ new WeakMap();
async function accountManagement() {
  const c = await member.current();
  if (!c) return [await member.management()];
  const last = profiles.get(c);
  const identity = last && Date.now() - last.time < 5e3 ? last.identity : await profile(c);
  let balance = "暂时无法查询";
  try {
    if (member.matches(c)) balance = quotaLabel((await member.usage.balance(c)).remaining);
  } catch (error) {
    if (error instanceof SessionExpired) await member.expire(c);
  }
  if (!member.matches(c)) return member.ctx.errors.raise("interaction_required");
  const [card] = await member.components();
  const { query, paused, items, explanation } = await member.rewards.actions(c);
  const accounts = await member.management();
  if (!member.matches(c)) return member.ctx.errors.raise("interaction_required");
  return [
    { ...card, ...identity, details: [{ label: "听时余额", value: balance }] },
    query,
    {
      type: "section",
      id: "listening",
      title: "听时管理",
      icon: "audio",
      subtitle: paused ? "领取已暂停，请先在官方 App 核对余额" : null,
      children: [...items, {
        type: "text",
        id: "rights",
        text: "会员与已购内容\n每集按当前账号的授权播放，不会自动购买。\n\n听时结算\n使用听时前会请你确认。按实际收听时间和倍速结算，暂停和缓冲不计时。\n\n" + explanation
      }]
    },
    accounts
  ];
}
var account = {
  async onForeground({ signal }) {
    await member.foreground(signal);
  },
  async getState() {
    const c = await member.current();
    if (member.retryForm) return { status: "unknown", components: [member.retryForm] };
    if (c) {
      const identity = await profile(c);
      if (member.matches(c)) {
        profiles.set(c, { time: Date.now(), identity });
        const components = await member.components();
        const automatic = member.ctx.dialog?.accountForeground && await member.rewards.automatic();
        if (!member.matches(c)) return member.ctx.errors.raise("interaction_required");
        return {
          status: "signedIn",
          ...automatic ? { foregroundIntervalSeconds: 300 } : {},
          components: components.map((component) => component.type === "profileCard" && identity ? { ...component, ...identity } : component),
          entries: [{ id: "membership", label: "会员中心", icon: "star", target: "member-center" }]
        };
      }
      if (await member.current()) return member.ctx.errors.raise("interaction_required");
    }
    return { status: "signedOut", components: await member.components() };
  },
  async getPage({ target, cursor, collectionId }) {
    if (target !== "member-center" || cursor !== null || collectionId !== null) throw new Error("会员中心页面参数无效。");
    if (!await member.current()) return member.ctx.errors.raise("interaction_required");
    const components = await accountManagement();
    return { kind: "document", document: { components } };
  }
};

// src/albums.mts
function albumId(id) {
  const value = /^album:([1-9]\d{0,18})$/u.exec(id)?.[1];
  if (!value) throw new Error("专辑 ID 无效");
  return value;
}
function trackId(album, track) {
  return "album:" + album + ":track:" + track;
}
function trackPage(id) {
  return web + "sound/" + id;
}
function summary(item, id) {
  const title = text(item.albumTitle) ?? text(item.title);
  if (!title) throw new Error("专辑缺少标题");
  const paid = item.isPaid ?? item.is_paid;
  const state = item.serialState ?? item.is_finished ?? item.isFinished;
  const category = text(item.category_title ?? item.categoryTitle);
  const tags = text(item.tags ?? item.tagStr)?.split(/[,，]/u).map((t) => t.trim()).filter(Boolean) ?? [];
  const latest = text(item.lastUptrackTitle ?? item.lastUpdateTrack);
  const lastId = nativeId(item.lastUptrackId);
  const url = web + "album/" + id;
  return {
    id: "album:" + id,
    title,
    url,
    contentKind: "audio",
    coverOrientation: "square",
    author: text(item.nickname ?? item.anchorName ?? item.albumUserNickName),
    coverUrl: cover(item.coverLarge ?? item.coverMiddle ?? item.cover_path ?? item.albumCoverPath ?? item.cover),
    description: text(item.intro) ?? text(item.shortIntro) ?? text(item.description),
    language: null,
    status: state === 2 ? "completed" : state === 1 ? "ongoing" : "unknown",
    access: paid === false ? "free" : paid === true ? "paid" : "unknown",
    chapterCount: count(item.tracks ?? item.albumTrackCount ?? item.trackCount),
    wordCount: null,
    publishedAt: date(item.createdAt ?? item.created_at),
    updatedAt: date(item.lastUptrackAt ?? item.updatedAt ?? item.updated_at),
    latestChapter: latest ? {
      id: lastId ? trackId(id, lastId) : null,
      title: latest,
      url: lastId ? trackPage(lastId) : null,
      updatedAt: date(item.lastUptrackAt)
    } : null,
    categories: category ? [category] : [],
    tags: [...new Set(tags)].slice(0, 64),
    attributes: []
  };
}
function albums(items) {
  const seen = /* @__PURE__ */ new Set();
  return items.flatMap((item, index) => {
    const id = nativeId(item.albumId ?? item.id);
    if (!id || seen.has(id) || item.isDeleted || item.isNoCopyright || !(text(item.title) ?? text(item.albumTitle))) return [];
    seen.add(id);
    return [{ content: summary(item, id), index }];
  });
}
async function albumInfo(id) {
  const item = await request(mobile + "v1/album/info", { albumId: id, device: "android" });
  if (nativeId(item.albumId) !== id) throw new Error("专辑信息不匹配");
  if (item.isNoCopyright === true || item.isDeleted === true) blocked("该专辑已下架或暂无版权。");
  return item;
}
async function getDetail({ id }) {
  const key = albumId(id);
  const album = summary(await albumInfo(key), key);
  return { ...album, aliases: [], catalogUrl: album.url };
}
function offset(cursor, target) {
  if (cursor === null) return 0;
  const value = cursor.startsWith(target + ":") ? nativeId(cursor.slice(target.length + 1)) : null;
  if (value === null || !Number.isSafeInteger(Number(value))) throw new Error("分页游标无效");
  return Number(value);
}
var pageLength = 20;
async function search({ query, cursor, pageSize: pageSize2 }) {
  const kw = query.trim();
  const empty = { items: [], nextCursor: null, totalCount: 0 };
  if (!kw) return empty;
  const link = /^https?:\/\/(?:www\.|m\.)?ximalaya\.com\/album\/([1-9]\d{0,18})\/?(?:[?#].*)?$/iu.exec(kw);
  if (link?.[1]) {
    if (cursor !== null) return empty;
    const id = link[1];
    return { items: [summary(await albumInfo(id), id)], nextCursor: null, totalCount: 1 };
  }
  const start = offset(cursor, "search");
  const page = Math.floor(start / pageLength) + 1;
  const data = await request(web + "revision/search", {
    kw,
    core: "album",
    page,
    rows: pageLength,
    device: "iPhone",
    condition: "relation",
    spellchecker: true
  });
  const result = row(row(data.result).response);
  if (result.start !== (page - 1) * pageLength || result.pageSize !== void 0 && result.pageSize !== pageLength) {
    throw new Error("搜索页码不匹配");
  }
  const totalCount = count(result.numFound);
  const docs = rows(result.docs);
  const from = start % pageLength;
  const batch = docs.slice(from, from + pageSize2);
  const more = docs.length > 0 && totalCount !== null && page * pageLength < totalCount;
  const next = from + batch.length < docs.length ? start + batch.length : more ? page * pageLength : null;
  return { items: albums(batch).map((item) => item.content), nextCursor: next === null ? null : "search:" + next, totalCount };
}
async function searchSuggestions({ cursor, pageSize: pageSize2 }) {
  if (cursor !== null) return { items: [], nextCursor: null };
  const { hots } = await request(web + "revision/search/hotWord", {});
  const terms = Array.isArray(hots) ? hots.map(text).filter((t) => t !== null) : [];
  return { items: [...new Set(terms)].slice(0, pageSize2).map((query) => ({ query, metric: null })), nextCursor: null };
}

// src/discovery.mts
var ranking = "https://pc.ximalaya.com/simple-revision-for-pc/rank/v4/";
var sorts = ["综合", "最近更新", "最多播放"];
async function categories() {
  const data = await request(web + "revision/category/v2/allCategory", {});
  const seen = /* @__PURE__ */ new Set();
  return rows(data.categories).filter((c) => !c.parentId && c.isDisplay !== false).sort((a, b) => (count(a.orderNum) ?? 0) - (count(b.orderNum) ?? 0)).flatMap((c) => {
    const id = nativeId(c.id);
    const title = text(c.title);
    if (!id || !title || seen.has(id)) return [];
    seen.add(id);
    return [{ id, title, target: "category:" + id + ":1", count: null, icon: "audio", url: null }];
  });
}
async function chart(id) {
  const data = await request(ranking + "element", { rankingId: id });
  const block = rows(data.rankList).find((r) => r.contentType === 2 && nativeId(r.rankId) === id);
  if (!block) throw new Error("专辑榜单不存在");
  return { title: text(block.title), list: rows(block.albums) };
}
async function rankings() {
  const data = await request(ranking + "rankTabs", { sceneId: 1 });
  const group = rows(data.tabLists).find((t) => t.id === 1);
  const ranks = rows(group?.tabWraps).slice(0, 4).flatMap((t) => {
    const id = nativeId(t.rankingId);
    const title = text(t.name);
    return id && title ? [{ id, title, target: "rank:" + id, count: null, icon: "ranking", url: null }] : [];
  });
  if (!ranks[0]) throw new Error("全站榜单暂不可用");
  return { ranks, first: await chart(ranks[0].id) };
}
async function categoryPage(id, sort, start) {
  const page = Math.floor(start / pageLength) + 1;
  const data = await request(web + "revision/category/v2/albums", {
    categoryId: id,
    pageNum: page,
    pageSize: pageLength,
    sort
  });
  const total = count(data.total);
  const list = rows(data.albums);
  if (data.pageNum !== page || data.pageSize !== pageLength || total === null || list.length > pageLength) {
    throw new Error("分类页码不匹配");
  }
  return { list, more: list.length > 0 && page * pageLength < total };
}
function entries(list, rankStart) {
  return albums(list).map(({ content, index }) => ({
    content,
    rank: rankStart === void 0 ? null : rankStart + index,
    metric: null,
    recommendation: null
  }));
}
function section(id, title, icon, child) {
  return { type: "section", id, title, icon, subtitle: null, children: [child] };
}
function document(components) {
  return { kind: "document", document: { components } };
}
async function home(pageSize2) {
  const [charts, channels] = await Promise.allSettled([rankings(), categories()]);
  const components = [...await member.discovery(), {
    type: "searchInput",
    id: "search",
    label: "搜索专辑",
    placeholder: "输入关键词或粘贴喜马拉雅专辑链接",
    submitLabel: "搜索"
  }];
  if (charts.status === "fulfilled") {
    const { ranks, first } = charts.value;
    const free = first.list.filter((item) => item.isPaid === false);
    const picks = free.length ? free : first.list;
    const items = entries(picks.slice(0, Math.min(pageSize2, 10)));
    if (items.length) {
      components.push(section(
        "picks",
        (first.title ?? "全站榜单") + (free.length ? " · 免费专辑" : ""),
        "hot",
        { type: "contentCollection", id: "featured", layout: "shelf", items, continuation: null }
      ));
    }
    components.push(section(
      "charts",
      "全站榜单",
      "ranking",
      { type: "categoryCollection", id: "ranks", layout: "chips", categories: ranks }
    ));
  }
  if (channels.status === "fulfilled" && channels.value.length) {
    components.push(section(
      "categories",
      "专辑分类",
      "category",
      { type: "categoryCollection", id: "channels", layout: "grid", categories: channels.value }
    ));
  }
  if (components.length === 1) throw new Error("喜马拉雅榜单与分类暂不可用");
  return document(components);
}
async function discover({ target, cursor, collectionId, pageSize: pageSize2, dialog }) {
  if (dialog) return { ...document([]), dialogReply: await member.act(dialog) };
  if (cursor === null !== (collectionId === null)) throw new Error("发现分页参数不完整");
  if (target === null && cursor === null) return home(pageSize2);
  if (target === "member-accounts" && cursor === null) return document(await accountManagement());
  if (!target) throw new Error("发现目标无效");
  const id = "albums:" + target;
  if (collectionId !== null && collectionId !== id) throw new Error("发现列表不匹配");
  const start = offset(cursor, target);
  const category = /^category:([1-9]\d{0,18}):([123])$/u.exec(target);
  const rank = /^rank:([1-9]\d{0,18})$/u.exec(target);
  let list;
  let from;
  let more = false;
  const components = [];
  if (category) {
    const channel = category[1];
    const sort = category[2];
    const result = await categoryPage(channel, sort, start);
    list = result.list;
    more = result.more;
    from = start % pageLength;
    components.push({
      type: "tabs",
      id: "sort",
      selectedTabId: sort,
      tabs: sorts.map((label, i) => ({ id: String(i + 1), label, target: "category:" + channel + ":" + (i + 1) }))
    });
  } else if (rank) {
    list = (await chart(rank[1])).list;
    from = start;
  } else {
    throw new Error("发现目标无效");
  }
  const slice = list.slice(from, from + pageSize2);
  const items = entries(slice, rank ? start + 1 : void 0);
  const next = from + slice.length < list.length ? start + slice.length : more ? start - from + pageLength : null;
  const continuation = next === null ? null : { target, cursor: target + ":" + next };
  if (collectionId !== null) return { kind: "append", collectionId, items, continuation };
  components.push({ type: "contentCollection", id, layout: rank ? "ranking" : "coverGrid", items, continuation });
  return document(components);
}

// src/media-url.mts
function mediaUrl(value) {
  if (value.length > 16384 || /[\u0000-\u001f\s#]/.test(value) || /_preview_/i.test(value)) return "";
  const cdn = /^(https?):\/\/((?:[a-z0-9-]+\.)*xmcdn\.com)(?::(?:80|443))?(\/[^\s]*)$/i.exec(value);
  if (cdn) return "https://" + cdn[2] + cdn[3];
  const redirect = /^https?:\/\/mobile\.ximalaya\.com(?::(?:80|443))?(\/mobile\/redirect\/free\/play\/[1-9][0-9]{0,18}(?:\/[01])?)$/i.exec(value);
  return redirect ? "https://mobile.ximalaya.com" + redirect[1] : "";
}
function audioUrl(value, id, authorized = false) {
  if (typeof value !== "string") return null;
  const raw = mediaUrl(value);
  if (!raw || !URL.canParse(raw)) return null;
  const url = new URL(raw);
  if (url.hostname === "mobile.ximalaya.com") {
    const path = "/mobile/redirect/free/play/" + id;
    return [path, path + "/0", path + "/1"].includes(url.pathname) ? url : null;
  }
  if (url.hostname.startsWith("image") || url.hostname === "fdfs.xmcdn.com") return null;
  const standard = /^\/(?:storages|group\d+)\/.+/u.test(url.pathname);
  if (!authorized && !standard && !/^\/[\w.-]+$/u.test(url.pathname)) return null;
  if (/\.(?:mp3|m4a|aac)$/iu.test(url.pathname)) return url;
  if (authorized && (standard || url.pathname.startsWith("/download/")) && /\/[^/.]+$/u.test(url.pathname)) return url;
  return null;
}

// src/paid-audio.mts
function paidDescriptorParts(ep) {
  if (ep.length > 16384 || !/^[A-Za-z0-9+/_-]+={0,2}$/.test(ep)) return [];
  const raw = Buffer.from(normalizedBase64(ep), "base64");
  const key = "MZe3GV3txvMOKb1p";
  const state = new Uint8Array(256);
  for (let i2 = 0; i2 < 256; i2++) state[i2] = i2;
  let j = 0;
  for (let i2 = 0; i2 < 256; i2++) {
    j = j + state[i2] + key.charCodeAt(i2 % key.length) & 255;
    const swap = state[i2];
    state[i2] = state[j];
    state[j] = swap;
  }
  let i = 0;
  j = 0;
  for (let n = 0; n < raw.length; n++) {
    i = i + 1 & 255;
    j = j + state[i] & 255;
    const swap = state[i];
    state[i] = state[j];
    state[j] = swap;
    raw[n] = raw[n] ^ state[state[i] + state[j] & 255];
  }
  const parts = new TextDecoder().decode(raw).trim().split("-");
  return parts.length === 4 && parts.every((p) => p.length > 0 && p.length < 2048) && /^[a-fA-F0-9]{32}$/.test(parts[1]) && /^[0-9]{10,20}$/.test(parts[3]) ? parts : [];
}
async function paidMediaUrl(r, track, album, uid2) {
  if (r.ret !== 0 || !audioMatches(r, track, album) || audioAccess(r) !== "full" || audioFlag(r.isAuthorized ?? r.is_authorized) !== true || !/^[1-9][0-9]{0,19}$/.test(uid2) || !r.fileId || !r.ep || !r.domain || !r.apiVersion || !/^[0-9]+\.[0-9]+\.[0-9]+$/.test(r.apiVersion) || !Number.isInteger(r.duration) || (r.duration ?? 0) <= 0 || (r.duration ?? 0) > 2147483647) return "";
  const domain = /^https?:\/\/((?:[a-z0-9-]+\.)*xmcdn\.com)\/?$/i.exec(r.domain);
  if (!domain) return "";
  try {
    const filename = await new AudioCrypto().paidFilename(r.fileId);
    if (!/^[A-Za-z0-9][A-Za-z0-9/_.-]*\.(?:m4a|mp3)$/.test(filename) || filename.split("/").some((s) => !s || s === "." || s === "..")) return "";
    const parts = paidDescriptorParts(r.ep);
    if (!parts.length) return "";
    const query = "buy_key=" + encodeURIComponent(parts[0]) + "&duration=" + r.duration + "&sign=" + parts[1] + "&timestamp=" + parts[3] + "&token=" + encodeURIComponent(parts[2]) + "&uid=" + uid2 + "&is_charge=true";
    return mediaUrl("https://" + domain[1] + "/download/" + r.apiVersion + "/" + filename + "?" + query);
  } catch (_) {
    return "";
  }
}

// src/member-audio.mts
function memberLocked(track, supportsUsage = false) {
  const access = audioAccess(track);
  if (access === "denied" || audioFlag(track.isPublic) === false || audioFlag(track.isNoCopyright) === true || audioFlag(track.isDeleted) === true) return true;
  if (isPublicTrack(track)) return false;
  const authorized = audioFlag(track.isAuthorized ?? track.is_authorized);
  if (access === "full" && (authorized === true || audioFlag(track.isPaid ?? track.is_paid) !== true)) return false;
  if (supportsUsage && access === "quota" && audioFlag(track.isPaid ?? track.is_paid) === true) return null;
  return authorized === void 0 ? null : true;
}
var PlaybackDenied = class extends Error {
};
var SignedInfoUnavailable = class extends Error {
  expired;
  constructor(error) {
    super(error instanceof PlaybackDenied || error instanceof SessionExpired ? error.message : "会员音频授权失败，请稍后重试。");
    this.expired = error instanceof SessionExpired;
  }
};
async function signedInfo(member2, c, trackId2, quota) {
  const codec = new AudioCrypto();
  const data = await codec.encrypt(JSON.stringify({ device: "android", trackId: trackId2, ...quota ? {
    a1: quota.newDevice ? "1" : String(quota.remaining),
    a2: String(Date.now()),
    a3: "0"
  } : {} }));
  const ticket = await codec.ticket(c);
  if (!member2.matches(c)) throw new SessionExpired();
  const url = "https://mobile.ximalaya.com/fmobile-track/fmobile/track/v2/baseInfo";
  const response = await accountFetch(member2.ctx, url, {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-tk": ticket, "User-Agent": listenAgent },
    body: JSON.stringify({ data })
  }, c);
  if (response.status !== 200) throw new PlaybackDenied(audioFailure(response.status));
  const envelope = row(await response.json());
  if (Number(envelope.ret) === 401) throw new SessionExpired();
  if (envelope.ret !== 0 || typeof envelope.data !== "string") {
    throw new PlaybackDenied(audioFailure(200, Number(envelope.ret)));
  }
  const decoded = row(JSON.parse(await codec.decrypt(envelope.data)));
  return row(typeof decoded.trackInfo === "string" ? JSON.parse(decoded.trackInfo) : decoded.trackInfo);
}
async function media(track, member2, c, key, album) {
  for (const candidate of [track.playUrl64, track.playUrl32]) {
    const url2 = audioUrl(candidate, key, true);
    if (url2) return url2;
  }
  let variants;
  try {
    variants = typeof track.playUrlList === "string" ? JSON.parse(track.playUrlList) : track.playUrlList;
  } catch {
  }
  if (Array.isArray(variants)) {
    for (const quality of ["mp3_64", "m4a_64", "mp3_32"]) {
      for (const variant of variants) {
        if (typeof variant?.type !== "string" || variant.type.toLowerCase() !== quality || typeof variant.url !== "string") continue;
        try {
          const value = variant.url.startsWith("http") ? variant.url : await new AudioCrypto().decrypt(variant.url);
          const url2 = audioUrl(value, key, true);
          if (url2) return url2;
        } catch {
        }
      }
    }
  }
  if (!member2.matches(c)) throw new SessionExpired();
  const url = "https://mpaywsa.ximalaya.com/mobile/track/pay/" + key + "/ts-" + Date.now() + "?device=android";
  const response = await accountFetch(member2.ctx, url, { method: "GET", headers: { "User-Agent": listenAgent } }, c);
  if (response.status !== 200) throw new PlaybackDenied(audioFailure(response.status));
  const info = row(await response.json());
  if (Number(info.ret) === 401) throw new SessionExpired();
  if (info.ret !== 0) throw new PlaybackDenied(audioFailure(200, Number(info.ret)));
  return audioUrl(await paidMediaUrl(info, key, album, c.token.split("&")[0]), key, true);
}
async function memberTrack(member2, c, key, album, playbackSession) {
  let track = await signedInfo(member2, c, key).catch((error) => {
    throw new SignedInfoUnavailable(error);
  });
  if (!member2.matches(c)) throw new SessionExpired();
  let quota;
  if (playbackSession && audioMatches(track, key, album) && audioAccess(track) === "quota" && audioFlag(track.isPaid ?? track.is_paid) === true && memberLocked(track, true) === null) {
    quota = await member2.usage.balance(c);
    if (!quota.newDevice && quota.remaining <= 0) throw new PlaybackDenied("听时不足，请检查官方听时余额。");
    if (!member2.matches(c)) throw new SessionExpired();
    track = await signedInfo(member2, c, key, quota);
    if (!member2.matches(c)) throw new SessionExpired();
  }
  if (!audioMatches(track, key, album) || memberLocked(track) !== false && !(quota && audioAccess(track) === "quota" && audioFlag(track.isPaid ?? track.is_paid) === true && memberLocked(track, true) === null)) {
    throw new PlaybackDenied("该账号未取得本集的完整收听权限。");
  }
  const url = await media(track, member2, c, key, album);
  if (!member2.matches(c)) throw new SessionExpired();
  if (!url) throw new PlaybackDenied("该单集暂时没有可用的完整音频。");
  const usage = quota && playbackSession ? member2.usage.offer(c, album, playbackSession, quota) : void 0;
  return { title: track.title, createdAt: track.createdAt, url, usage };
}

// src/content-limits.ts
var contentLimits = Object.freeze({
  "inlineBytes": 10485760,
  "novelBytes": 10485760,
  "novelMetadataBytes": 1048576,
  "rpcEnvelopeBytes": 65536,
  "catalogItems": 1e5,
  "mangaPages": 1e5,
  "labelCharacters": 4096,
  "metadataCharacters": 1048576,
  "idCharacters": 65536,
  "cursorCharacters": 65536,
  "resourceTokenCharacters": 262144,
  "upstreamUrlCharacters": 65536,
  "urlCharacters": 266240,
  "httpHeaderBytes": 294912,
  "headerValueCharacters": 65536,
  "imageBytes": 52428800,
  "coverBytes": 52428800,
  "hlsBytes": 10485760,
  "sourceHtmlBytes": 67108864,
  "cacheEntryBytes": 67108864,
  "cacheTotalBytes": 1073741824,
  "sourceDecodePixels": 1e8,
  "novelAttemptSeconds": 90,
  "contentTimeoutSeconds": 300,
  "readerWaitSeconds": 330,
  "localFileBytes": 2147483648,
  "localExpandedBytes": 17179869184,
  "localEntries": 2e5,
  "epubContainerBytes": 67108864,
  "epubXhtmlBytes": 134217728,
  "epubMetadataBytes": 16777216,
  "epubResourceBytes": 104857600,
  "epubBlocks": 1e6,
  "epubDepth": 512,
  "epubNodes": 2e6,
  "epubTableRows": 1e5,
  "epubTableColumns": 1e4,
  "shelfItems": 1e4,
  "pluginArtifactBytes": 268435456,
  "pluginBatchBytes": 2147483648,
  "pluginArchiveBytes": 268435456,
  "pluginArchiveEntryBytes": 268435456,
  "pluginArchiveExpandedBytes": 536870912,
  "pluginArchiveEntries": 1e5
});

// src/tracks.mts
var pageSize = 200;
var groupSize = 1e3;
var deferredGroups = true;
function confirmedFree(track) {
  if (track.isPublic != null && audioFlag(track.isPublic) !== true || audioFlag(track.isNoCopyright) === true || audioFlag(track.isDeleted) === true || audioAccess(track) !== "full") return false;
  const paid = audioFlag(track.isPaid ?? track.is_paid);
  const free = audioFlag(track.isFree ?? track.is_free);
  const authorized = audioFlag(track.isAuthorized ?? track.is_authorized);
  return paid !== true && (free === true || paid === false && authorized !== false && free !== false);
}
function episode(track, album, order, signedIn, supportsUsage = false) {
  const id = nativeId(track.trackId ?? track.track_id ?? track.id);
  const title = text(track.title);
  if (!id || !title || !audioMatches(track, id, album)) throw new Error("单集信息不匹配");
  return {
    id: trackId(album, id),
    order,
    title,
    url: trackPage(id),
    volumeTitle: null,
    wordCount: null,
    updatedAt: date(track.createdAt),
    isLocked: isPublicTrack(track) ? false : signedIn ? memberLocked(track, supportsUsage) : true,
    attributes: []
  };
}
async function loadPage(album, isAsc, pageId) {
  const response = await request(mobile + "v1/album/track/v2", { albumId: album, pageId, pageSize, isAsc, device: "android" });
  const data = row(response.data);
  const total = count(data.totalCount);
  const tracks = rows(data.list);
  const start = (pageId - 1) * pageSize;
  if (data.pageId !== pageId || data.pageSize !== pageSize || total === null || total > contentLimits.catalogItems || tracks.length !== Math.min(pageSize, total - start)) {
    throw new Error("专辑目录不完整，请刷新后重试");
  }
  return { total, tracks };
}
async function getChapters({ id, groupId, supportsDeferredGroups, supportsAudioUsage }) {
  const album = albumId(id);
  const prefix = id + ":from:";
  const start = groupId === void 0 ? 0 : Number(nativeId(groupId.slice(prefix.length))) - 1;
  if (groupId !== void 0 && (!groupId.startsWith(prefix) || start < 0 || start >= contentLimits.catalogItems || start % groupSize !== 0)) throw new Error("专辑分组不存在");
  const session = await member.current();
  const info = await albumInfo(album);
  const isAsc = info.isRecordDesc !== true;
  const firstPage = start / pageSize + 1;
  const first = await loadPage(album, isAsc, firstPage);
  const total = first.total;
  if (total === 0 && groupId === void 0) return { items: [], groups: [] };
  if (start >= total) throw new Error("专辑分组不存在");
  const split = supportsDeferredGroups && total > 5e3;
  const length = split ? groupSize : total;
  const groups = Array.from({ length: Math.ceil(total / length) }, (_, order) => {
    const base = order * length;
    return {
      id: prefix + (base + 1),
      order,
      title: split ? "第 " + (base + 1) + "–" + Math.min(total, base + length) + " 集" : "节目"
    };
  });
  const current = groupId === void 0 ? groups[0] : groups.find((g) => g.id === groupId);
  if (!current) throw new Error("专辑分组不存在");
  const end = Math.min(total, start + length);
  const items = [];
  const seen = /* @__PURE__ */ new Set();
  const lastPage = Math.ceil(end / pageSize);
  for (let page = firstPage; page <= lastPage; page += 3) {
    const batch = await Promise.all(Array.from({ length: Math.min(3, lastPage - page + 1) }, (_, index) => page + index === firstPage ? first : loadPage(album, isAsc, page + index)));
    for (const result of batch) {
      if (result.total !== total) throw new Error("专辑目录已变化，请刷新");
      for (const track of result.tracks) {
        const item = episode(track, album, items.length, !!session, supportsAudioUsage);
        if (seen.has(item.id)) throw new Error("专辑目录包含重复单集");
        seen.add(item.id);
        items.push(item);
      }
    }
  }
  if (!member.matches(session)) blocked("登录状态已变化，请刷新目录。");
  const loaded = { ...current, order: 0, episodes: items };
  return {
    items,
    groups: groupId ? [loaded] : groups.map((g) => g.order === 0 ? loaded : { ...g, deferred: true, episodes: [] })
  };
}
async function getContent({ id, chapterId, playbackSession }) {
  const album = albumId(id);
  const prefix = id + ":track:";
  const key = chapterId.startsWith(prefix) ? nativeId(chapterId.slice(prefix.length)) : null;
  if (!key) throw new Error("单集 ID 无效");
  const owner = member;
  const session = await owner.current();
  let unavailable;
  if (session) {
    try {
      const track2 = await memberTrack(owner, session, key, album, playbackSession);
      if (member !== owner || !member.matches(session)) throw new SessionExpired();
      return {
        chapterId,
        contentKind: "audio",
        title: text(track2.title),
        updatedAt: date(track2.createdAt),
        text: null,
        pages: [],
        media: audio(track2.url),
        ...track2.usage ? { audioUsage: track2.usage } : {}
      };
    } catch (error) {
      if (member !== owner || !member.matches(session)) blocked("登录状态已变化，请重新播放。");
      if (error instanceof SessionExpired) {
        await owner.expire(session);
        blocked(error.message);
      }
      if (!(error instanceof SignedInfoUnavailable)) {
        blocked(error instanceof PlaybackDenied ? error.message : "会员音频解析失败，请稍后重试。");
      }
      unavailable = error;
      if (error.expired) await owner.expire(session);
    }
  }
  const track = await request(mobile + "track/" + key, { device: "android" }).catch((error) => {
    if (unavailable) blocked(unavailable.message);
    throw error;
  });
  if (owner !== member || !member.matches(unavailable?.expired ? void 0 : session)) blocked("登录状态已变化，请重新播放。");
  const url = audioUrl(track.playUrl64, key) ?? audioUrl(track.playUrl32, key);
  if (unavailable) {
    if (!audioMatches(track, key, album) || !confirmedFree(track) || !url) blocked(unavailable.message);
  } else {
    if (!audioMatches(track, key, album)) throw new Error("单集与专辑不匹配");
    if (!isPublicTrack(track)) blocked("该单集未开放完整收听，请在喜马拉雅查看收听权限。");
  }
  return {
    chapterId,
    contentKind: "audio",
    title: text(track.title),
    updatedAt: date(track.createdAt),
    text: null,
    pages: [],
    media: audio(url)
  };
}

// src/index.mts
var audioUsage = (event) => member.usage.handle(event);
export {
  account,
  activate,
  audioUsage,
  deferredGroups,
  discover,
  getChapters,
  getContent,
  getDetail,
  search,
  searchSuggestions
};
