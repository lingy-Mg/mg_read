/** 来自《听喜马拉雅》原包，仅用于当前账号经服务端授权的播放响应。 */
import { createHash, createCipheriv, createDecipheriv, randomUUID } from 'node:crypto';
import { normalizedBase64 } from './auth-policy.mjs';
import type { Credentials } from './account.mjs';

const bytes = (value:string) => Buffer.from(value);
const hexBytes = (value:string) => Buffer.from(value,'hex');
const hash = (name:string,data:Uint8Array) => createHash(name).update(data).digest();
const join = (parts:Uint8Array[]) => Buffer.concat(parts);
export class AudioCrypto {
  private async cipher(data: Uint8Array, encrypt: boolean, keyBytes?: Uint8Array): Promise<Uint8Array> {
    const key = keyBytes ?? hexBytes('bf56792c145e706d1dd26c04feba6a8c');
    const c = encrypt ? createCipheriv('aes-128-ecb',key,null) : createDecipheriv('aes-128-ecb',key,null);
    return Buffer.concat([c.update(data), c.final()]);
  }
  async encrypt(text: string): Promise<string> {
    const raw = Buffer.from(await this.cipher(bytes(text), true)).toString('base64').replaceAll('+','-').replaceAll('/','_');
    let result = '';
    for (let i = 0; i < raw.length; i += 76) result += raw.substring(i, i + 76) + '\n';
    return result;
  }
  async decrypt(text: string): Promise<string> {
    if (text.length > 4194304) throw new Error('响应过大');
    const raw = Buffer.from(normalizedBase64(text),'base64');
    return new TextDecoder().decode(await this.cipher(raw, false));
  }
  async paidFilename(text: string): Promise<string> {
    if (text.length > 16384 || !/^[A-Za-z0-9+/_-]+={0,2}$/.test(text)) throw new Error('音源信息无效');
    const raw = Buffer.from(normalizedBase64(text),'base64');
    return new TextDecoder().decode(await this.cipher(raw, false, hexBytes('6130516e6a54614139596963526a3748'))).trim();
  }
  async ticket(c: Credentials, attributes?: string): Promise<string> {
    const uid = c.token.split('&')[0];
    const identity = hash('MD5', bytes(uid + '|' + c.device));
    const random = hexBytes(randomUUID().replaceAll('-',''));
    const t = Math.floor(Date.now() / 1000);
    const stamp = new Uint8Array([(t >>> 24) & 255, (t >>> 16) & 255, (t >>> 8) & 255, t & 255]);
    const xor = new Uint8Array(16);
    for (let i = 0; i < 16; i++) xor[i] = random[i]! ^ identity[i]!;
    const payload = join([stamp, identity, xor]);
    const suffix = bytes('com.ximalaya.ting.lite!1.3.24!3.4.10.3!' + (attributes ?? ('b=lite&s=lite_track_play_url&&u=' + uid)));
    const material = hexBytes('b0b1a8ac34e66efa95c7f4157cf8b6ba33dfc2075e41fb964f2e12dcaa');
    const digest = hash('SHA256', join([payload, bytes('TAC'), material, suffix]));
    return 'TAC' + join([payload, digest, suffix]).toString('base64url');
  }
}
