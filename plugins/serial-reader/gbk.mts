// Legacy search forms expect percent-encoded GBK bytes. Build the reverse table once per plugin.
const gbk = new Map<string, string>();
export function gbkQuery(query: string) {
  if (!gbk.size) {
    const decoder = new TextDecoder('gbk');
    for (let a = 0x81; a <= 0xfe; a++) {
      for (let b = 0x40; b <= 0xfe; b++) {
        if (b === 0x7f) continue;
        const char = decoder.decode(Uint8Array.of(a, b));
        if (char !== '�') gbk.set(char, '%' + a.toString(16) + '%' + b.toString(16));
      }
    }
  }
  return Array.from(query, c => gbk.get(c) ?? encodeURIComponent(c)).join('');
}
