import { encodeUtf8, safeParts } from './Safety';

interface ZipEntry { name: string; xml: string; }
const XML = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
function escapeXml(value: string): string {
  return value.replace(/[\x00-\x08\x0b\x0c\x0e-\x1f\ufffe\uffff]/g, '\ufffd').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&apos;');
}
function crc32(bytes: Uint8Array): number {
  let crc = -1;
  for (const b of bytes) {
    crc ^= b;
    for (let j = 0; j < 8; j++) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
  }
  return (crc ^ -1) >>> 0;
}
function put16(out: number[], value: number): void { out.push(value & 255, (value >>> 8) & 255); }
function put32(out: number[], value: number): void { put16(out, value); put16(out, value >>> 16); }
function append(out: number[], bytes: Uint8Array | number[]): void { for (const b of bytes) out.push(b); }
function zip(entries: ZipEntry[]): Uint8Array {
  const out: number[] = [];
  const central: number[] = [];
  for (const entry of entries) {
    const name = encodeUtf8(entry.name);
    const data = encodeUtf8(XML + entry.xml);
    if (out.length + data.length > 2 * 1024 * 1024) throw new Error('生成文档超过 2 MB');
    const offset = out.length;
    const crc = crc32(data);
    put32(out, 0x04034b50); put16(out, 20); put16(out, 0x800); put16(out, 0); put16(out, 0); put16(out, 33);
    put32(out, crc); put32(out, data.length); put32(out, data.length); put16(out, name.length); put16(out, 0);
    append(out, name); append(out, data);
    put32(central, 0x02014b50); put16(central, 20); put16(central, 20); put16(central, 0x800); put16(central, 0);
    put16(central, 0); put16(central, 33); put32(central, crc); put32(central, data.length); put32(central, data.length);
    put16(central, name.length); put16(central, 0); put16(central, 0); put16(central, 0); put16(central, 0); put32(central, 0); put32(central, offset);
    append(central, name);
  }
  const start = out.length;
  append(out, central); put32(out, 0x06054b50); put16(out, 0); put16(out, 0); put16(out, entries.length); put16(out, entries.length);
  put32(out, central.length); put32(out, start); put16(out, 0);
  return new Uint8Array(out);
}
const REL = 'http://schemas.openxmlformats.org/package/2006/relationships';
const OFFICE = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
function relationships(target: string): string {
  return `<Relationships xmlns="${REL}"><Relationship Id="rId1" Type="${OFFICE}/officeDocument" Target="${target}"/></Relationships>`;
}
function contentTypes(overrides: string): string {
  return `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>${overrides}</Types>`;
}
export function makeDocx(title: string, paragraphs: string[]): Uint8Array {
  if (typeof title !== 'string' || !Array.isArray(paragraphs) || paragraphs.length > 1000) throw new Error('文档参数无效');
  let body = '';
  const texts = [title, ...paragraphs];
  for (let i = 0; i < texts.length; i++) {
    const value = texts[i];
    if (typeof value !== 'string' || value.length > 30000 || body.length > 500000) throw new Error('文档内容过大或无效');
    if (!value && i === 0) continue;
    const style = i === 0 ? '<w:rPr><w:b/><w:sz w:val="36"/></w:rPr>' : '';
    body += `<w:p><w:r>${style}<w:t xml:space="preserve">${escapeXml(value)}</w:t></w:r></w:p>`;
  }
  return zip([
    { name: '[Content_Types].xml', xml: contentTypes('<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>') },
    { name: '_rels/.rels', xml: relationships('word/document.xml') },
    { name: 'word/document.xml', xml: `<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>${body}<w:sectPr/></w:body></w:document>` }
  ]);
}
export type Cell = string | number | boolean | null;
function colName(col: number): string {
  let result = '';
  while (col > 0) { col--; result = String.fromCharCode(65 + col % 26) + result; col = Math.floor(col / 26); }
  return result;
}
export function makeXlsx(sheetName: string, rows: Cell[][]): Uint8Array {
  if (typeof sheetName !== 'string' || !sheetName || sheetName.length > 31 || /[\[\]:*?\/\\]/.test(sheetName) || sheetName.startsWith("'") || sheetName.endsWith("'")) throw new Error('工作表名称无效');
  if (!Array.isArray(rows) || rows.length > 2000) throw new Error('工作表行数超限');
  let body = '';
  let count = 0;
  for (let r = 0; r < rows.length; r++) {
    if (!Array.isArray(rows[r]) || rows[r].length > 100) throw new Error('工作表列数超限');
    body += `<row r="${r + 1}">`;
    for (let c = 0; c < rows[r].length; c++) {
      const value = rows[r][c];
      if (++count > 10000 || body.length > 500000) throw new Error('单元格数量或文本超限');
      if (value === null) continue;
      const ref = colName(c + 1) + (r + 1);
      if (typeof value === 'number' && Number.isFinite(value)) body += `<c r="${ref}"><v>${value}</v></c>`;
      else if (typeof value === 'boolean') body += `<c r="${ref}" t="b"><v>${value ? 1 : 0}</v></c>`;
      else if (typeof value === 'string' && value.length <= 30000) body += `<c r="${ref}" t="inlineStr"><is><t xml:space="preserve">${escapeXml(value)}</t></is></c>`;
      else throw new Error('单元格参数无效');
    }
    body += '</row>';
  }
  const ns = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  return zip([
    { name: '[Content_Types].xml', xml: contentTypes('<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>') },
    { name: '_rels/.rels', xml: relationships('xl/workbook.xml') },
    { name: 'xl/workbook.xml', xml: `<workbook xmlns="${ns}" xmlns:r="${OFFICE}"><sheets><sheet name="${escapeXml(sheetName)}" sheetId="1" r:id="rId1"/></sheets></workbook>` },
    { name: 'xl/_rels/workbook.xml.rels', xml: `<Relationships xmlns="${REL}"><Relationship Id="rId1" Type="${OFFICE}/worksheet" Target="worksheets/sheet1.xml"/></Relationships>` },
    { name: 'xl/worksheets/sheet1.xml', xml: `<worksheet xmlns="${ns}"><sheetData>${body}</sheetData></worksheet>` }
  ]);
}

function read16(bytes: Uint8Array, offset: number): number {
  return bytes[offset] | (bytes[offset + 1] << 8);
}
function read32(bytes: Uint8Array, offset: number): number {
  return (read16(bytes, offset) | (read16(bytes, offset + 2) << 16)) >>> 0;
}
function unescapeXml(text: string): string {
  // One decoding pass: an escaped literal such as &amp;#65; must stay literal.
  return text.replace(/&(?:lt|gt|quot|apos|amp|#\d{1,8}|#x[\da-fA-F]{1,6});/g, (entity: string): string => {
    if (entity === '&lt;') return '<';
    if (entity === '&gt;') return '>';
    if (entity === '&quot;') return '"';
    if (entity === '&apos;') return "'";
    if (entity === '&amp;') return '&';
    const hex = entity[2] === 'x';
    const code = parseInt(entity.slice(hex ? 3 : 2, -1), hex ? 16 : 10);
    if (code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff) ||
      (code < 32 && code !== 9 && code !== 10 && code !== 13)) return '\ufffd';
    return String.fromCodePoint(code);
  });
}
export function extractOfficeText(xml: string, word: boolean, shared: string[] = []): string {
  if (/<!DOCTYPE|<!ENTITY/i.test(xml)) throw new Error('禁止 XML DTD 和实体声明');
  if (word) {
    const paragraphs = xml.match(/<w:p(?:\s[^>]*)?>[\s\S]*?<\/w:p>/g) || [];
    const results: string[] = [];
    let total = 0;
    for (const paragraph of paragraphs) {
      const texts = paragraph.match(/<w:t(?:\s[^>]*)?>[\s\S]*?<\/w:t>/g) || [];
      const value = texts.map((t: string) => unescapeXml(t.slice(t.indexOf('>') + 1, -6))).join('');
      total += value.length + 1;
      if (total > 2 * 1024 * 1024) throw new Error('提取文本超过限制');
      results.push(value);
    }
    return results.join('\n');
  }
  const rows = xml.match(/<row(?:\s[^>]*)?>[\s\S]*?<\/row>/g) || [];
  const values: string[] = [];
  let total = 0;
  for (const row of rows) {
    const cells = row.match(/<c(?:\s[^>]*)?>[\s\S]*?<\/c>/g) || [];
    const result: string[] = [];
    for (const cell of cells) {
      const ref = cell.match(/\br="([A-Z]+\d+)"/);
      const text = cell.match(/<(?:t|v)(?:\s[^>]*)?>([\s\S]*?)<\/(?:t|v)>/);
      if (ref && text) {
        const value = /\bt="s"/.test(cell) ? shared[Number(text[1])] ?? '' : unescapeXml(text[1]);
        total += value.length + ref[1].length + 3;
        if (total > 2 * 1024 * 1024) throw new Error('提取文本超过限制');
        result.push(ref[1] + ': ' + value);
      }
    }
    values.push(result.join('\t'));
  }
  return values.join('\n');
}
export function extractSharedStrings(xml: string): string[] {
  if (/<!DOCTYPE|<!ENTITY/i.test(xml)) throw new Error('禁止 XML DTD 和实体声明');
  const members = xml.match(/<si(?:\s[^>]*)?>[\s\S]*?<\/si>/g) || [];
  const output: string[] = [];
  for (const member of members) {
    const texts = member.match(/<t(?:\s[^>]*)?>[\s\S]*?<\/t>/g) || [];
    output.push(texts.map((t: string) => unescapeXml(t.slice(t.indexOf('>') + 1, -4))).join(''));
  }
  return output;
}

class Bits {
  private cursor: number = 0;
  private source: Uint8Array;
  constructor(source: Uint8Array) { this.source = source; }
  read(count: number): number {
    if (this.cursor + count > this.source.length * 8) throw new Error('DEFLATE 数据截断');
    let value = 0;
    for (let i = 0; i < count; i++) {
      value |= ((this.source[this.cursor >>> 3] >>> (this.cursor & 7)) & 1) << i;
      this.cursor++;
    }
    return value;
  }
  align(): void { this.cursor = (this.cursor + 7) & ~7; }
}
class Huffman {
  private table: Map<number, number> = new Map<number, number>();
  constructor(lengths: number[]) {
    const counts = new Array<number>(16).fill(0);
    const next = new Array<number>(16).fill(0);
    for (const len of lengths) {
      if (len < 0 || len > 15) throw new Error('DEFLATE Huffman 长度无效');
      if (len) counts[len]++;
    }
    let code = 0;
    for (let i = 1; i <= 15; i++) {
      code = (code + counts[i - 1]) << 1;
      if (code + counts[i] > (1 << i)) throw new Error('DEFLATE Huffman 码无效');
      next[i] = code;
    }
    for (let i = 0; i < lengths.length; i++) {
      const len = lengths[i];
      if (len) this.table.set((1 << len) | next[len]++, i);
    }
  }
  symbol(bits: Bits): number {
    let code = 1;
    for (let len = 1; len <= 15; len++) {
      code = (code << 1) | bits.read(1);
      const value = this.table.get(code);
      if (value !== undefined) return value;
    }
    throw new Error('DEFLATE Huffman 码未定义');
  }
}
const LENGTHS = [3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258];
const LENGTH_EXTRA = [0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0];
const DISTANCES = [1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577];
function dynamicTrees(bits: Bits): Huffman[] {
  const hlit = bits.read(5) + 257;
  const hdist = bits.read(5) + 1;
  const hclen = bits.read(4) + 4;
  if (hlit > 286 || hdist > 32) throw new Error('DEFLATE Huffman 表无效');
  const order = [16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15];
  const codeLengths = new Array<number>(19).fill(0);
  for (let i = 0; i < hclen; i++) codeLengths[order[i]] = bits.read(3);
  const codes = new Huffman(codeLengths);
  const lengths: number[] = [];
  while (lengths.length < hlit + hdist) {
    const symbol = codes.symbol(bits);
    if (symbol <= 15) lengths.push(symbol);
    else {
      if (symbol === 16 && !lengths.length) throw new Error('DEFLATE 长度重复无效');
      const len = symbol === 16 ? lengths[lengths.length - 1] : 0;
      const repeat = symbol === 16 ? bits.read(2) + 3 : symbol === 17 ? bits.read(3) + 3 : bits.read(7) + 11;
      if (lengths.length + repeat > hlit + hdist) throw new Error('DEFLATE 长度越界');
      for (let i = 0; i < repeat; i++) lengths.push(len);
    }
  }
  if (!lengths[256]) throw new Error('DEFLATE 缺少结束码');
  return [new Huffman(lengths.slice(0, hlit)), new Huffman(lengths.slice(hlit))];
}
export function inflateRaw(source: Uint8Array, expected: number): Uint8Array {
  if (expected < 0 || expected > 2 * 1024 * 1024) throw new Error('ZIP 解压数据超过限制');
  const bits = new Bits(source);
  const output = new Uint8Array(expected);
  let cursor = 0;
  let final = 0;
  let blocks = 0;
  while (!final) {
    if (++blocks > 10000) throw new Error('DEFLATE 分块过多');
    final = bits.read(1);
    const type = bits.read(2);
    if (type === 0) {
      bits.align();
      const length = bits.read(16);
      if ((length ^ 0xffff) !== bits.read(16) || cursor + length > expected) throw new Error('DEFLATE 原始块无效');
      for (let i = 0; i < length; i++) output[cursor++] = bits.read(8);
      continue;
    }
    if (type === 3) throw new Error('DEFLATE 分块类型无效');
    let trees: Huffman[];
    if (type === 1) {
      const lengths = new Array<number>(288).fill(8);
      lengths.fill(9, 144, 256); lengths.fill(7, 256, 280);
      trees = [new Huffman(lengths), new Huffman(new Array<number>(32).fill(5))];
    } else trees = dynamicTrees(bits);
    while (true) {
      const literal = trees[0].symbol(bits);
      if (literal === 256) break;
      if (literal < 256) {
        if (cursor >= expected) throw new Error('ZIP 解压长度超限');
        output[cursor++] = literal;
        continue;
      }
      const index = literal - 257;
      if (index >= LENGTHS.length) throw new Error('DEFLATE 长度码无效');
      const length = LENGTHS[index] + bits.read(LENGTH_EXTRA[index]);
      const code = trees[1].symbol(bits);
      if (code >= DISTANCES.length) throw new Error('DEFLATE 距离码无效');
      const distance = DISTANCES[code] + bits.read(Math.max(0, (code >> 1) - 1));
      if (distance > cursor || cursor + length > expected) throw new Error('DEFLATE 引用越界');
      for (let i = 0; i < length; i++) { output[cursor] = output[cursor - distance]; cursor++; }
    }
  }
  if (cursor !== expected) throw new Error('ZIP 解压长度不匹配');
  return output;
}
function readZipMember(bytes: Uint8Array, name: string, maxTotal: number, maxMember: number): Uint8Array {
  if (bytes.length < 22 || bytes.length > maxTotal) throw new Error('Office 文件过大或损坏');
  const wanted = encodeUtf8(name);
  let end = bytes.length - 22;
  while (end >= Math.max(0, bytes.length - 65557) && (read32(bytes, end) !== 0x06054b50 || end + 22 + read16(bytes, end + 20) !== bytes.length)) end--;
  if (end < Math.max(0, bytes.length - 65557) || read16(bytes, end + 4) || read16(bytes, end + 6)) throw new Error('ZIP 中央目录无效');
  const count = read16(bytes, end + 10);
  let offset = read32(bytes, end + 16);
  const centralStart = offset;
  const centralEnd = offset + read32(bytes, end + 12);
  if (count > 1000 || centralEnd !== end || read16(bytes, end + 8) !== count) throw new Error('ZIP 中央目录超限或损坏');
  for (let entry = 0; entry < count; entry++) {
    if (offset + 46 > centralEnd || read32(bytes, offset) !== 0x02014b50) throw new Error('ZIP 成员无效');
    const flags = read16(bytes, offset + 8);
    const method = read16(bytes, offset + 10);
    const crc = read32(bytes, offset + 16);
    const size = read32(bytes, offset + 20);
    const uncompressed = read32(bytes, offset + 24);
    const nameSize = read16(bytes, offset + 28);
    const next = offset + 46 + nameSize + read16(bytes, offset + 30) + read16(bytes, offset + 32);
    const local = read32(bytes, offset + 42);
    if (next > centralEnd) throw new Error('ZIP 成员越界');
    let matched = wanted.length === nameSize;
    for (let i = 0; matched && i < nameSize; i++) matched = wanted[i] === bytes[offset + 46 + i];
    if (matched) {
      if (flags & 1 || uncompressed > maxMember || local + 30 > centralStart || read32(bytes, local) !== 0x04034b50) throw new Error('Office ZIP 成员加密、超限或损坏');
      const localName = read16(bytes, local + 26);
      const start = local + 30 + localName + read16(bytes, local + 28);
      if (localName !== nameSize || start + size > centralStart || read16(bytes, local + 8) !== method) throw new Error('Office ZIP 成员头不匹配');
      for (let i = 0; i < nameSize; i++) if (bytes[local + 30 + i] !== wanted[i]) throw new Error('Office ZIP 成员名称不匹配');
      const source = bytes.slice(start, start + size);
      let content: Uint8Array;
      if (method === 0 && size === uncompressed) content = source;
      else if (method === 8) content = inflateRaw(source, uncompressed);
      else throw new Error('ZIP 压缩方式不支持');
      if (crc32(content) !== crc) throw new Error('Office 文档 CRC 检查失败');
      return content;
    }
    offset = next;
  }
  throw new Error('找不到所需的 Office 文档内容');
}
export function readStoredOffice(bytes: Uint8Array, name: string): Uint8Array {
  return readZipMember(bytes, name, 2 * 1024 * 1024, 2 * 1024 * 1024);
}
function decodeUtf8(bytes: Uint8Array): string {
  let out = '';
  let i = 0;
  while (i < bytes.length) {
    const b0 = bytes[i++];
    if (b0 < 0x80) {
      out += String.fromCharCode(b0);
    } else if ((b0 & 0xe0) === 0xc0 && i < bytes.length) {
      const b1 = bytes[i++];
      out += String.fromCharCode(((b0 & 0x1f) << 6) | (b1 & 0x3f));
    } else if ((b0 & 0xf0) === 0xe0 && i + 1 < bytes.length) {
      const b1 = bytes[i++];
      const b2 = bytes[i++];
      out += String.fromCharCode(((b0 & 0x0f) << 12) | ((b1 & 0x3f) << 6) | (b2 & 0x3f));
    } else if ((b0 & 0xf8) === 0xf0 && i + 2 < bytes.length) {
      const b1 = bytes[i++];
      const b2 = bytes[i++];
      const b3 = bytes[i++];
      const cp = ((b0 & 0x07) << 18) | ((b1 & 0x3f) << 12) | ((b2 & 0x3f) << 6) | (b3 & 0x3f);
      if (cp <= 0x10ffff) out += String.fromCodePoint(cp);
      else out += '\ufffd';
    } else {
      out += '\ufffd';
    }
  }
  return out;
}
export function listZipEntries(bytes: Uint8Array, maxTotal: number = 4 * 1024 * 1024): string[] {
  if (bytes.length < 22 || bytes.length > maxTotal) throw new Error('ZIP 文件过大或损坏');
  let end = bytes.length - 22;
  while (end >= Math.max(0, bytes.length - 65557) && (read32(bytes, end) !== 0x06054b50 || end + 22 + read16(bytes, end + 20) !== bytes.length)) end--;
  if (end < Math.max(0, bytes.length - 65557) || read16(bytes, end + 4) || read16(bytes, end + 6)) throw new Error('ZIP 中央目录无效');
  const count = read16(bytes, end + 10);
  let offset = read32(bytes, end + 16);
  const centralEnd = offset + read32(bytes, end + 12);
  if (count > 1000 || centralEnd !== end || read16(bytes, end + 8) !== count) throw new Error('ZIP 中央目录超限或损坏');
  const names: string[] = [];
  for (let entry = 0; entry < count; entry++) {
    if (offset + 46 > centralEnd || read32(bytes, offset) !== 0x02014b50) throw new Error('ZIP 成员无效');
    const nameSize = read16(bytes, offset + 28);
    const next = offset + 46 + nameSize + read16(bytes, offset + 30) + read16(bytes, offset + 32);
    if (next > centralEnd) throw new Error('ZIP 成员越界');
    names.push(decodeUtf8(bytes.slice(offset + 46, offset + 46 + nameSize)));
    offset = next;
  }
  return names;
}
interface SheetRef { name: string; target: string; }
export function extractXlsxWorkbookText(bytes: Uint8Array): string {
  const entries = listZipEntries(bytes, 2 * 1024 * 1024);
  const entrySet = new Set<string>(entries);
  let shared: string[] = [];
  if (entrySet.has('xl/sharedStrings.xml')) {
    shared = extractSharedStrings(decodeUtf8(readStoredOffice(bytes, 'xl/sharedStrings.xml')));
  }
  const sheets: SheetRef[] = [];
  if (entrySet.has('xl/workbook.xml') && entrySet.has('xl/_rels/workbook.xml.rels')) {
    const wbXml = decodeUtf8(readStoredOffice(bytes, 'xl/workbook.xml'));
    if (/<!DOCTYPE|<!ENTITY/i.test(wbXml)) throw new Error('禁止 XML DTD 和实体声明');
    const relsXml = decodeUtf8(readStoredOffice(bytes, 'xl/_rels/workbook.xml.rels'));
    if (/<!DOCTYPE|<!ENTITY/i.test(relsXml)) throw new Error('禁止 XML DTD 和实体声明');
    const relMap = new Map<string, string>();
    const relMatches = relsXml.match(/<Relationship(?:\s[^>]*)?\/?>/g) || [];
    for (const rel of relMatches) {
      const idMatch = rel.match(/\bId="([^"]+)"/);
      const targetMatch = rel.match(/\bTarget="([^"]+)"/);
      if (idMatch && targetMatch) {
        let target = targetMatch[1].replace(/^\/+/, '');
        if (!target.startsWith('xl/')) target = 'xl/' + target;
        relMap.set(idMatch[1], target);
      }
    }
    const sheetMatches = wbXml.match(/<sheet(?:\s[^>]*)?\/?>/g) || [];
    for (const s of sheetMatches) {
      const nameMatch = s.match(/\bname="([^"]*)"/);
      const ridMatch = s.match(/\br:id="([^"]+)"/);
      if (ridMatch) {
        const target = relMap.get(ridMatch[1]);
        if (target && entrySet.has(target)) {
          sheets.push({ name: nameMatch ? unescapeXml(nameMatch[1]) : target, target: target });
        }
      }
    }
  }
  if (!sheets.length) {
    if (!entrySet.has('xl/worksheets/sheet1.xml')) throw new Error('找不到所需的 Office 文档内容');
    sheets.push({ name: 'Sheet1', target: 'xl/worksheets/sheet1.xml' });
  }
  if (sheets.length === 1) {
    const xml = decodeUtf8(readStoredOffice(bytes, sheets[0].target));
    return extractOfficeText(xml, false, shared);
  }
  const sections: string[] = [];
  let total = 0;
  const limit = Math.min(sheets.length, 20);
  for (let i = 0; i < limit; i++) {
    const sheet = sheets[i];
    const xml = decodeUtf8(readStoredOffice(bytes, sheet.target));
    const text = extractOfficeText(xml, false, shared);
    const section = '[工作表: ' + sheet.name + ']\n' + text;
    total += section.length + 2;
    if (total > 2 * 1024 * 1024) throw new Error('提取文本超过限制');
    sections.push(section);
  }
  return sections.join('\n\n');
}
export function extractPptxText(bytes: Uint8Array): string {
  const entries = listZipEntries(bytes, 2 * 1024 * 1024);
  const slides: Array<{ index: number; name: string }> = [];
  for (const name of entries) {
    const m = name.match(/^ppt\/slides\/slide(\d+)\.xml$/i);
    if (m) slides.push({ index: Number(m[1]), name: name });
  }
  slides.sort((a: { index: number; name: string }, b: { index: number; name: string }): number => a.index - b.index);
  const sections: string[] = [];
  let total = 0;
  const limit = Math.min(slides.length, 100);
  for (let i = 0; i < limit; i++) {
    const slide = slides[i];
    const xml = decodeUtf8(readStoredOffice(bytes, slide.name));
    if (/<!DOCTYPE|<!ENTITY/i.test(xml)) throw new Error('禁止 XML DTD 和实体声明');
    const paragraphs = xml.match(/<a:p(?:\s[^>]*)?>[\s\S]*?<\/a:p>/g) || [];
    const lines: string[] = [];
    for (const p of paragraphs) {
      const texts = p.match(/<a:t(?:\s[^>]*)?>[\s\S]*?<\/a:t>/g) || [];
      const line = texts.map((t: string): string => unescapeXml(t.slice(t.indexOf('>') + 1, -6))).join('');
      if (line.trim()) lines.push(line);
    }
    if (lines.length) {
      const section = '[幻灯片 ' + slide.index + ']\n' + lines.join('\n');
      total += section.length + 2;
      if (total > 2 * 1024 * 1024) throw new Error('提取文本超过限制');
      sections.push(section);
    }
  }
  return sections.join('\n\n');
}
function inflateRawDynamic(source: Uint8Array, maxSize: number = 512 * 1024): Uint8Array {
  const bits = new Bits(source);
  const output: number[] = [];
  let final = 0;
  let blocks = 0;
  while (!final) {
    if (++blocks > 10000) throw new Error('DEFLATE 分块过多');
    final = bits.read(1);
    const type = bits.read(2);
    if (type === 0) {
      bits.align();
      const length = bits.read(16);
      if ((length ^ 0xffff) !== bits.read(16) || output.length + length > maxSize) throw new Error('DEFLATE 原始块无效');
      for (let i = 0; i < length; i++) output.push(bits.read(8));
      continue;
    }
    if (type === 3) throw new Error('DEFLATE 分块类型无效');
    let trees: Huffman[];
    if (type === 1) {
      const lengths = new Array<number>(288).fill(8);
      lengths.fill(9, 144, 256); lengths.fill(7, 256, 280);
      trees = [new Huffman(lengths), new Huffman(new Array<number>(32).fill(5))];
    } else trees = dynamicTrees(bits);
    while (true) {
      const literal = trees[0].symbol(bits);
      if (literal === 256) break;
      if (literal < 256) {
        if (output.length >= maxSize) throw new Error('ZIP 解压长度超限');
        output.push(literal);
        continue;
      }
      const index = literal - 257;
      if (index >= LENGTHS.length) throw new Error('DEFLATE 长度码无效');
      const length = LENGTHS[index] + bits.read(LENGTH_EXTRA[index]);
      const code = trees[1].symbol(bits);
      if (code >= DISTANCES.length) throw new Error('DEFLATE 距离码无效');
      const distance = DISTANCES[code] + bits.read(Math.max(0, (code >> 1) - 1));
      if (distance > output.length || output.length + length > maxSize) throw new Error('DEFLATE 引用越界');
      for (let i = 0; i < length; i++) output.push(output[output.length - distance]);
    }
  }
  return new Uint8Array(output);
}
function bytesToLatin1(bytes: Uint8Array): string {
  let out = '';
  for (let i = 0; i < bytes.length; i++) out += String.fromCharCode(bytes[i]);
  return out;
}
function decodePdfLiteral(raw: string): string {
  let out = '';
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i];
    if (ch === '\\' && i + 1 < raw.length) {
      const next = raw[++i];
      if (next === 'n') out += '\n';
      else if (next === 'r') out += '\r';
      else if (next === 't') out += '\t';
      else if (next === 'b') out += '\b';
      else if (next === 'f') out += '\f';
      else if (next === '(' || next === ')' || next === '\\') out += next;
      else if (next === '\r' || next === '\n') {
        if (next === '\r' && raw[i + 1] === '\n') i++;
      } else if (next >= '0' && next <= '7') {
        let oct = next;
        if (i + 1 < raw.length && raw[i + 1] >= '0' && raw[i + 1] <= '7') oct += raw[++i];
        if (i + 1 < raw.length && raw[i + 1] >= '0' && raw[i + 1] <= '7') oct += raw[++i];
        out += String.fromCharCode(parseInt(oct, 8) & 0xff);
      } else {
        out += next;
      }
    } else {
      out += ch;
    }
  }
  return out;
}
function decodePdfHex(hex: string): string {
  const clean = hex.replace(/\s+/g, '');
  const padded = clean.length % 2 === 1 ? clean + '0' : clean;
  const bytes = new Uint8Array(padded.length / 2);
  for (let i = 0; i < bytes.length; i++) {
    bytes[i] = parseInt(padded.slice(i * 2, i * 2 + 2), 16) || 0;
  }
  if (bytes.length >= 2 && bytes[0] === 0xfe && bytes[1] === 0xff) {
    let out = '';
    for (let i = 2; i + 1 < bytes.length; i += 2) {
      out += String.fromCharCode((bytes[i] << 8) | bytes[i + 1]);
    }
    return out;
  }
  return decodeUtf8(bytes);
}
function extractPdfTextFromContent(content: string): string {
  const parts: string[] = [];
  const btRegex = /BT\b([\s\S]*?)\bET\b/g;
  let btMatch: RegExpExecArray | null = btRegex.exec(content);
  while (btMatch !== null) {
    const block = btMatch[1];
    let i = 0;
    const len = block.length;
    const lineParts: string[] = [];
    while (i < len) {
      const ch = block[i];
      if (ch === '(') {
        let depth = 1;
        let start = ++i;
        while (i < len && depth > 0) {
          if (block[i] === '\\') i += 2;
          else if (block[i] === '(') { depth++; i++; }
          else if (block[i] === ')') { depth--; if (depth > 0) i++; }
          else i++;
        }
        lineParts.push(decodePdfLiteral(block.slice(start, i)));
        i++;
      } else if (ch === '<' && block[i + 1] !== '<') {
        const end = block.indexOf('>', i + 1);
        if (end < 0) break;
        lineParts.push(decodePdfHex(block.slice(i + 1, end)));
        i = end + 1;
      } else if (ch === 'T' && (block[i + 1] === 'd' || block[i + 1] === 'D' || block[i + 1] === '*')) {
        if (lineParts.length) { parts.push(lineParts.join('')); lineParts.length = 0; }
        i += 2;
      } else {
        i++;
      }
    }
    if (lineParts.length) parts.push(lineParts.join(''));
    btMatch = btRegex.exec(content);
  }
  return parts.map((p: string): string => p.trim()).filter((p: string): boolean => !!p).join('\n');
}
export function extractPdfText(bytes: Uint8Array): string {
  if (bytes.length > 2 * 1024 * 1024) throw new Error('PDF 文件超过 2 MB');
  const headerSlice = bytesToLatin1(bytes.slice(0, Math.min(1024, bytes.length)));
  if (!headerSlice.includes('%PDF-')) throw new Error('无效的 PDF 文件头');
  const full = bytesToLatin1(bytes);
  if (/\/Encrypt\b/.test(full)) throw new Error('不支持读取加密的 PDF 文件');
  const chunks: string[] = [];
  let cursor = 0;
  let streams = 0;
  while (streams < 400) {
    const sIdx = full.indexOf('stream', cursor);
    if (sIdx < 0) break;
    const dictStart = Math.max(0, sIdx - 512);
    const dict = full.slice(dictStart, sIdx);
    let dataStart = sIdx + 6;
    if (bytes[dataStart] === 0x0d && bytes[dataStart + 1] === 0x0a) dataStart += 2;
    else if (bytes[dataStart] === 0x0a || bytes[dataStart] === 0x0d) dataStart += 1;
    else { cursor = dataStart; continue; }
    const eIdx = full.indexOf('endstream', dataStart);
    if (eIdx < 0) break;
    let dataEnd = eIdx;
    while (dataEnd > dataStart && (bytes[dataEnd - 1] === 0x0a || bytes[dataEnd - 1] === 0x0d)) dataEnd--;
    streams++;
    cursor = eIdx + 9;
    if (/\/(?:DCTDecode|JPXDecode|JBIG2Decode|CCITTFaxDecode)\b/.test(dict)) continue;
    let content = '';
    if (/\/FlateDecode\b/.test(dict)) {
      if (dataEnd - dataStart >= 2) {
        const cmf = bytes[dataStart];
        const flg = bytes[dataStart + 1];
        if ((cmf & 0x0f) === 8) {
          const skip = (flg & 0x20) ? 6 : 2;
          try {
            const inflated = inflateRawDynamic(bytes.slice(dataStart + skip, dataEnd), 512 * 1024);
            content = bytesToLatin1(inflated);
          } catch (_) { continue; }
        }
      }
    } else {
      content = bytesToLatin1(bytes.slice(dataStart, dataEnd));
    }
    if (content.includes('BT') && content.includes('ET')) {
      const extracted = extractPdfTextFromContent(content);
      if (extracted) chunks.push(extracted);
    }
  }
  const result = chunks.join('\n\n').trim();
  if (!result) return '[PDF 未检测到可提取文本层，可能是扫描件或纯图片 PDF，请使用图片提字或视觉看图处理]';
  return result;
}
export interface BundleFile { path: string; data: Uint8Array; }
export interface SessionBundleManifest {
  version: number;
  title: string;
  draft: string;
  turnsJson: string;
  steps: string[];
  modelAddress: string;
  modelId: string;
  chatOnly: boolean;
  files: string[];
}
export interface UnpackedSessionBundle {
  manifest: SessionBundleManifest;
  files: BundleFile[];
}
export function zipBinary(entries: BundleFile[]): Uint8Array {
  if (entries.length > 24) throw new Error('会话包文件数量超限');
  const out: number[] = [];
  const central: number[] = [];
  let total = 0;
  for (const entry of entries) {
    const name = encodeUtf8(entry.path);
    const data = entry.data;
    total += data.length;
    if (total > 4 * 1024 * 1024) throw new Error('会话包超过 4 MB');
    const offset = out.length;
    const crc = crc32(data);
    put32(out, 0x04034b50); put16(out, 20); put16(out, 0x800); put16(out, 0); put16(out, 0); put16(out, 33);
    put32(out, crc); put32(out, data.length); put32(out, data.length); put16(out, name.length); put16(out, 0);
    append(out, name); append(out, data);
    put32(central, 0x02014b50); put16(central, 20); put16(central, 20); put16(central, 0x800); put16(central, 0);
    put16(central, 0); put16(central, 33); put32(central, crc); put32(central, data.length); put32(central, data.length);
    put16(central, name.length); put16(central, 0); put16(central, 0); put16(central, 0); put16(central, 0); put32(central, 0); put32(central, offset);
    append(central, name);
  }
  const start = out.length;
  append(out, central); put32(out, 0x06054b50); put16(out, 0); put16(out, 0); put16(out, entries.length); put16(out, entries.length);
  put32(out, central.length); put32(out, start); put16(out, 0);
  return new Uint8Array(out);
}
export function packHagentBundle(manifest: SessionBundleManifest, files: BundleFile[]): Uint8Array {
  if (manifest.version !== 1) throw new Error('不支持的会话包版本');
  if (files.length > 12) throw new Error('会话包附件数量超限');
  const entries: BundleFile[] = [];
  const safeFileNames: string[] = [];
  for (const file of files) {
    const parts = safeParts(file.path);
    if (!parts.length) throw new Error('会话包附件路径无效');
    if (file.data.length > 2 * 1024 * 1024) throw new Error('单个附件超过 2 MB');
    const rel = parts.join('/');
    safeFileNames.push(rel);
    entries.push({ path: 'files/' + rel, data: file.data });
  }
  const finalManifest: SessionBundleManifest = {
    version: manifest.version,
    title: manifest.title,
    draft: manifest.draft,
    turnsJson: manifest.turnsJson,
    steps: manifest.steps,
    modelAddress: manifest.modelAddress,
    modelId: manifest.modelId,
    chatOnly: manifest.chatOnly,
    files: safeFileNames
  };
  entries.unshift({ path: 'hagent-session.json', data: encodeUtf8(JSON.stringify(finalManifest)) });
  return zipBinary(entries);
}
export function unpackHagentBundle(bytes: Uint8Array): UnpackedSessionBundle {
  if (bytes.length < 22 || bytes.length > 4 * 1024 * 1024) throw new Error('会话包过大或损坏');
  const manifestBytes = readZipMember(bytes, 'hagent-session.json', 4 * 1024 * 1024, 2 * 1024 * 1024);
  const manifest = JSON.parse(decodeUtf8(manifestBytes)) as SessionBundleManifest;
  if (!manifest || manifest.version !== 1 || !Array.isArray(manifest.files)) throw new Error('会话包清单无效');
  if (manifest.files.length > 12) throw new Error('会话包附件数量超限');
  const files: BundleFile[] = [];
  for (const rel of manifest.files) {
    const parts = safeParts(rel);
    if (!parts.length) throw new Error('会话包附件路径无效');
    const normalized = parts.join('/');
    const data = readZipMember(bytes, 'files/' + normalized, 4 * 1024 * 1024, 2 * 1024 * 1024);
    files.push({ path: normalized, data: data });
  }
  return { manifest: manifest, files: files };
}
