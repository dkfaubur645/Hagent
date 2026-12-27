export function safeParts(path: string): string[] {
  if (path === '' || path === '.') return [];
  if (typeof path !== 'string' || path.length > 1024 || /[\\:%\x00-\x1f\x7f]/.test(path)) throw new Error('无效的相对路径');
  const parts = path.split('/');
  for (const part of parts) {
    if (!part || part.length > 255 || part.startsWith('.') || part.toLowerCase() === 'node_modules' || part.trim() !== part || /[?*<>|"#]/.test(part) || /\.(pem|key|pfx|p12|kdbx)$/i.test(part) || /^(id_rsa|id_ed25519|credentials|secrets)(\.|$)/i.test(part)) {
      throw new Error('路径包含禁止访问的部分');
    }
  }
  return parts;
}

export function encodeUtf8(text: string): Uint8Array {
  const values: number[] = [];
  for (let i = 0; i < text.length; i++) {
    let code = text.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length) {
      const low = text.charCodeAt(i + 1);
      if (low >= 0xdc00 && low <= 0xdfff) { code = 0x10000 + ((code - 0xd800) << 10) + low - 0xdc00; i++; }
    }
    if (code >= 0xd800 && code <= 0xdfff) code = 0xfffd;
    if (code <= 0x7f) values.push(code);
    else if (code <= 0x7ff) values.push(0xc0 | (code >> 6), 0x80 | (code & 63));
    else if (code <= 0xffff) values.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 63), 0x80 | (code & 63));
    else values.push(0xf0 | (code >> 18), 0x80 | ((code >> 12) & 63), 0x80 | ((code >> 6) & 63), 0x80 | (code & 63));
  }
  return new Uint8Array(values);
}

export function replaceOnce(content: string, oldText: string, newText: string): string {
  if (!oldText) throw new Error('原文不能为空');
  const first = content.indexOf(oldText);
  if (first < 0 || content.indexOf(oldText, first + 1) >= 0) throw new Error('原文必须在文件中恰好出现一次');
  return content.slice(0, first) + newText + content.slice(first + oldText.length);
}

