/**
 * 只有成功连接或迁移旧配置时才写盘。密码、账号和图片签名密钥随连接加密保存，
 * 支持重启自动登录。本地密钥独立存放，不能抵御同时读取整个插件目录的进程。
 */
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import type { MgReadPluginContext } from '@mgread/source-api';
import { Dav, DavError, normalize } from './dav.mjs';

const invalid = () => new DavError('无法读取已保存的 WebDAV 连接，请重新填写或清除本机连接。');

function decode(value: unknown, length?: number) {
  if (typeof value !== 'string' || !value) throw invalid();
  const bytes = Buffer.from(value, 'base64url');
  if (bytes.toString('base64url') !== value || (length !== undefined && bytes.length !== length)) throw invalid();
  return bytes;
}

export class ConnectionStore {
  private readonly file: string;
  private readonly keyFile: string;

  constructor(private readonly ctx: MgReadPluginContext) {
    this.file = join(ctx.dataDir, 'webdav.json');
    this.keyFile = join(ctx.dataDir, 'webdav.key');
  }

  private async key(create: boolean) {
    if (create) {
      try {
        await writeFile(this.keyFile, randomBytes(32), { flag: 'wx', mode: 0o600 });
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code !== 'EEXIST') throw error;
      }
    }
    const key = await readFile(this.keyFile);
    if (key.length !== 32) throw invalid();
    return key;
  }

  async load(): Promise<Dav | undefined> {
    const text = await readFile(this.file, 'utf8').catch((error: NodeJS.ErrnoException) => {
      if (error.code !== 'ENOENT') throw error;
      return undefined;
    });
    if (text === undefined) return;
    const stored = JSON.parse(text);
    if (stored.version === undefined && typeof stored.password === 'string') {
      // 1.0.0 的明文配置只在完整写入新文件后才替换，迁移不会更改书架身份。
      const dav = new Dav(this.ctx, normalize(stored));
      await this.save(dav);
      return dav;
    }
    if (stored.version !== 2) throw invalid();
    const decipher = createDecipheriv('aes-256-gcm', await this.key(false), decode(stored.iv, 12));
    decipher.setAuthTag(decode(stored.tag, 16));
    const bytes = Buffer.concat([decipher.update(decode(stored.data)), decipher.final()]);
    const { settings, imageKey } = JSON.parse(bytes.toString('utf8'));
    return new Dav(this.ctx, normalize(settings), decode(imageKey, 32));
  }

  async save(dav: Dav) {
    await mkdir(this.ctx.dataDir, { recursive: true, mode: 0o700 });
    const iv = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', await this.key(true), iv);
    const payload = JSON.stringify({ settings: dav.settings, imageKey: dav.imageKey.toString('base64url') });
    const data = Buffer.concat([cipher.update(payload, 'utf8'), cipher.final()]);
    const record = JSON.stringify({
      version: 2, iv: iv.toString('base64url'), tag: cipher.getAuthTag().toString('base64url'), data: data.toString('base64url'),
    });
    const temp = this.file + '.' + randomBytes(12).toString('hex');
    try {
      await writeFile(temp, record, { flag: 'wx', mode: 0o600 });
      await rename(temp, this.file);
    } finally {
      await rm(temp, { force: true });
    }
  }

  async clear() {
    await rm(this.file, { force: true });
    await rm(this.keyFile, { force: true });
  }
}
