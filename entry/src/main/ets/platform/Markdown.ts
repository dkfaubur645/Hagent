export interface MarkdownSpan {
  text: string;
  bold: boolean;
  italic: boolean;
  code: boolean;
  link: string;
}
export interface MarkdownBlock {
  key: string;
  kind: string;
  text: string;
  level: number;
  spans: MarkdownSpan[];
  rows: string[][];
  tableColumns: number[];
  label: string;
  codeWidth: number;
  partial: boolean;
}

const MAX_PARSE = 120000;
const MAX_INLINE = 16000;
const MAX_BLOCKS = 400;
const MAX_COLUMNS = 16;
const MAX_TABLE_ROWS = 100;
const TABLE_MIN_WIDTH = 64;
const TABLE_MAX_WIDTH = 224;
const CACHE_SIZE = 8;
const cache = new Map<string, MarkdownBlock[]>();
let streamText = '';
let streamBlocks: MarkdownBlock[] = [];

function span(text: string, bold: boolean = false, italic: boolean = false, code: boolean = false, link: string = ''): MarkdownSpan {
  return { text: text, bold: bold, italic: italic, code: code, link: link };
}
function pushSpan(out: MarkdownSpan[], item: MarkdownSpan): void {
  if (!item.text) return;
  const last = out[out.length - 1];
  if (last && last.bold === item.bold && last.italic === item.italic && last.code === item.code && last.link === item.link) last.text += item.text;
  else out.push(item);
}
function safeLink(value: string): boolean {
  return value.length <= 2000 && /^(https?:\/\/|mailto:)/i.test(value) && !/[\s\x00-\x1f\x7f<>]/.test(value);
}
function closingEmphasis(text: string, start: number, marker: string, count: number): number {
  let i = start;
  while (i < text.length) {
    if (text[i] === '\\' && i + 1 < text.length) { i += 2; continue; }
    if (text[i] !== marker) { i++; continue; }
    let end = i + 1;
    while (text[end] === marker) end++;
    const length = end - i;
    if ((count === 1 && length !== 2) || (count >= 2 && length >= count)) {
      return length === 3 && count < 3 ? end - count : i;
    }
    i = end;
  }
  return -1;
}
function parseInlineRange(text: string, bold: boolean, italic: boolean, depth: number): MarkdownSpan[] {
  const out: MarkdownSpan[] = [];
  if (depth >= 4 || text.length > MAX_INLINE) return [span(text, bold, italic)];
  let plain = '';
  let position = 0;
  let probes = 0;
  while (position < text.length) {
    const c = text[position];
    if (c === '\\' && position + 1 < text.length && /[\\`*_{}\[\]()#+.!|>-]/.test(text[position + 1])) {
      plain += text[position + 1]; position += 2; continue;
    }
    if ((c !== '`' && c !== '*' && c !== '_' && c !== '[' && c !== '!') || ++probes > 200) {
      plain += c; position++; continue;
    }
    let consumed = 0;
    let rich: MarkdownSpan[] = [];
    if (c === '`') {
      let count = 1;
      while (text[position + count] === '`' && count < 32) count++;
      const marker = text.slice(position, position + count);
      const end = text.indexOf(marker, position + count);
      if (end >= position + count && text[end + count] !== '`') {
        rich = [span(text.slice(position + count, end), bold, italic, true)]; consumed = end + count - position;
      }
    } else if (c === '*' || c === '_') {
      let count = 1;
      while (count < 3 && text[position + count] === c) count++;
      const previous = position > 0 ? text[position - 1] : '';
      const start = position + count;
      const end = closingEmphasis(text, start, c, count);
      const intraWord = c === '_' && /[A-Za-z0-9]/.test(previous) && /[A-Za-z0-9]/.test(text[start] || '');
      if (!intraWord && end > start && !/\s/.test(text[start]) && !/\s/.test(text[end - 1])) {
        rich = parseInlineRange(text.slice(start, end), bold || count >= 2, italic || count === 1 || count === 3, depth + 1);
        consumed = end + count - position;
      }
    } else if (c === '[' || (c === '!' && text[position + 1] === '[')) {
      const image = c === '!';
      const start = position + (image ? 2 : 1);
      const end = text.indexOf(']', start);
      if (end >= start && text[end + 1] === '(') {
        let close = -1;
        let nesting = 1;
        for (let i = end + 2; i < Math.min(text.length, end + 2004); i++) {
          if (text[i] === '(') nesting++;
          if (text[i] === ')' && --nesting === 0) { close = i; break; }
          if (text[i] !== ')' && text[i] !== '(') continue;
        }
        if (close >= 0) {
          const label = text.slice(start, end);
          const address = text.slice(end + 2, close);
          if (image) rich = [span('图片：' + (label || '未命名') + (address ? '（' + address + '）' : ''), bold, italic)];
          else if (safeLink(address)) rich = [span((label ? label + '（' + address + '）' : address), bold, italic, false, address)];
          else rich = [span(label + '（' + address + '）', bold, italic)];
          consumed = close + 1 - position;
        }
      }
    }
    if (!consumed) { plain += c; position++; continue; }
    pushSpan(out, span(plain, bold, italic)); plain = '';
    for (const item of rich) pushSpan(out, item);
    position += consumed;
  }
  pushSpan(out, span(plain, bold, italic));
  return out;
}
export function parseInline(text: string): MarkdownSpan[] {
  return parseInlineRange(text, false, false, 0);
}
function textHash(text: string): string {
  let hash = 2166136261;
  for (let i = 0; i < text.length; i++) hash = Math.imul(hash ^ text.charCodeAt(i), 16777619);
  return (hash >>> 0).toString(36);
}
export interface TableLayout {
  widths: number[];
  total: number;
}

function estimateCellWidth(text: string, header: boolean): number {
  let line = 0;
  let widest = 0;
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code === 10 || code === 13) {
      widest = Math.max(widest, line);
      line = 0;
      continue;
    }
    if (code >= 0x0300 && code <= 0x036f) continue;
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length) {
      const low = text.charCodeAt(i + 1);
      if (low >= 0xdc00 && low <= 0xdfff) i++;
    }
    if (code === 9) line += 16;
    else if (code >= 0x1100) line += 14;
    else if ('ilI.,:!|` '.includes(text[i])) line += 4;
    else if ('MW@%'.includes(text[i])) line += 11;
    else line += 8;
    if (line >= TABLE_MAX_WIDTH) return TABLE_MAX_WIDTH;
  }
  const content = Math.max(widest, line);
  return Math.max(TABLE_MIN_WIDTH, Math.min(TABLE_MAX_WIDTH, Math.ceil(content * (header ? 1.08 : 1) + 24)));
}

export function estimateTableColumns(rows: string[][]): number[] {
  const count = Math.min(MAX_COLUMNS, rows[0]?.length ?? 0);
  const widths = new Array<number>(count).fill(TABLE_MIN_WIDTH);
  for (let r = 0; r < Math.min(rows.length, MAX_TABLE_ROWS + 1); r++) {
    for (let c = 0; c < Math.min(count, rows[r].length); c++) {
      widths[c] = Math.max(widths[c], estimateCellWidth(rows[r][c], r === 0));
    }
  }
  return widths;
}

export function fitTableColumns(preferred: number[], viewport: number): TableLayout {
  const widths = preferred.slice(0, MAX_COLUMNS).map((value: number) => Number.isFinite(value)
    ? Math.max(TABLE_MIN_WIDTH, Math.min(TABLE_MAX_WIDTH, Math.ceil(value))) : TABLE_MIN_WIDTH);
  let total = widths.reduce((sum: number, width: number) => sum + width, 0);
  // Reserve the two border pixels so a fitting table does not introduce a tiny scroll range.
  const target = Number.isFinite(viewport) ? Math.max(0, Math.floor(viewport) - 2) : 0;
  let extra = Math.max(0, target - total);
  while (extra > 0 && widths.some((width: number) => width < TABLE_MAX_WIDTH)) {
    const eligible = widths.filter((width: number) => width < TABLE_MAX_WIDTH).length;
    const share = Math.max(1, Math.floor(extra / eligible));
    for (let c = 0; c < widths.length && extra > 0; c++) {
      const add = Math.min(extra, share, TABLE_MAX_WIDTH - widths[c]);
      widths[c] += add;
      total += add;
      extra -= add;
    }
  }
  return { widths: widths, total: total };
}

function block(kind: string, text: string, index: number, level: number = 0, label: string = '', rows: string[][] = [], partial: boolean = false): MarkdownBlock {
  let codeWidth = 0;
  if (kind === 'code') {
    let lineWidth = 0;
    for (let i = 0; i < text.length; i++) {
      const code = text.charCodeAt(i);
      if (code === 10) {
        codeWidth = Math.max(codeWidth, lineWidth);
        lineWidth = 0;
      } else if (code === 9) {
        lineWidth += 32;
      } else {
        if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length) {
          const low = text.charCodeAt(i + 1);
          if (low >= 0xdc00 && low <= 0xdfff) i++;
        }
        lineWidth += code >= 0x1100 ? 15 : 8;
      }
      if (lineWidth >= 12000) { codeWidth = 12000; break; }
    }
    codeWidth = Math.max(codeWidth, lineWidth);
  }
  return { key: index + ':' + kind + ':' + level + ':' + textHash(text) + ':' + textHash(label) + ':' + partial,
    kind: kind, text: text, level: level,
    spans: kind === 'code' || kind === 'table' || kind === 'rule' ? [] : parseInline(text),
    rows: rows, tableColumns: kind === 'table' ? estimateTableColumns(rows) : [], label: label,
    codeWidth: Math.min(12000, Math.max(280, codeWidth + 28)), partial: partial };
}
function cells(line: string): string[] {
  const trimmed = line.trim();
  if (!trimmed.includes('|')) return [];
  const result: string[] = [];
  let current = '';
  let ticks = 0;
  for (let i = 0; i < trimmed.length; i++) {
    const c = trimmed[i];
    if (c === '\\' && trimmed[i + 1] === '|') { current += '|'; i++; }
    else if (c === '`') {
      let count = 1;
      while (trimmed[i + count] === '`') count++;
      if (!ticks) ticks = count;
      else if (ticks === count) ticks = 0;
      current += trimmed.slice(i, i + count);
      i += count - 1;
    }
    else if (c === '|' && !ticks) { result.push(current.trim()); current = ''; }
    else current += c;
  }
  result.push(current.trim());
  if (trimmed.startsWith('|')) result.shift();
  if (trimmed.endsWith('|') && !trimmed.endsWith('\\|')) result.pop();
  return result;
}
function isTableHeader(lines: string[], i: number): boolean {
  if (i + 1 >= lines.length) return false;
  const head = cells(lines[i]);
  const rule = cells(lines[i + 1]);
  return head.length >= 2 && head.length <= MAX_COLUMNS && rule.length === head.length && rule.every((value: string) => /^:?-{3,}:?$/.test(value));
}
function fence(line: string): RegExpMatchArray | null { return line.match(/^ {0,3}(`{3,}|~{3,})([^\r\n]*)$/); }
function rule(line: string): boolean { return /^ {0,3}(?:-\s*){3,}$/.test(line) || /^ {0,3}(?:\*\s*){3,}$/.test(line) || /^ {0,3}(?:_\s*){3,}$/.test(line); }
function list(line: string): RegExpMatchArray | null { return line.match(/^( *)([-+*]|\d{1,9}[.)])\s+(.*)$/); }
function startsBlock(lines: string[], i: number): boolean {
  const line = lines[i];
  return !line.trim() || !!fence(line) || rule(line) || /^ {0,3}#{1,6}(?:\s|$)/.test(line) || /^ {0,3}>/.test(line) || !!list(line) || isTableHeader(lines, i);
}
function parse(content: string, streaming: boolean): MarkdownBlock[] {
  const source = content.slice(0, MAX_PARSE).replace(/\r\n?/g, '\n');
  const lines = source.split('\n');
  const blocks: MarkdownBlock[] = [];
  let i = 0;
  while (i < lines.length && blocks.length < MAX_BLOCKS) {
    const line = lines[i];
    if (!line.trim()) { i++; continue; }
    const opening = fence(line);
    if (opening) {
      const marker = opening[1];
      const label = opening[2].trim().slice(0, 32);
      const code: string[] = [];
      i++;
      let closed = false;
      while (i < lines.length) {
        const candidate = fence(lines[i]);
        if (candidate && candidate[1][0] === marker[0] && candidate[1].length >= marker.length && !candidate[2].trim()) { closed = true; i++; break; }
        code.push(lines[i++]);
      }
      blocks.push(block('code', code.join('\n'), blocks.length, 0, label, [], streaming && !closed));
      continue;
    }
    if (rule(line)) { blocks.push(block('rule', line, blocks.length)); i++; continue; }
    const heading = line.match(/^ {0,3}(#{1,6})(?:\s+|$)(.*)$/);
    if (heading) { blocks.push(block('heading', heading[2].replace(/\s+#+\s*$/, ''), blocks.length, heading[1].length)); i++; continue; }
    if (isTableHeader(lines, i)) {
      const start = i;
      const header = cells(lines[i]);
      const rows: string[][] = [header];
      i += 2;
      while (i < lines.length && rows.length <= MAX_TABLE_ROWS) {
        const row = cells(lines[i]);
        if (!row.length || row.length > header.length) break;
        while (row.length < header.length) row.push('');
        rows.push(row); i++;
      }
      blocks.push(block('table', lines.slice(start, i).join('\n'), blocks.length, 0, '', rows));
      continue;
    }
    const item = list(line);
    if (item) {
      const marker = /^\d/.test(item[2]) ? item[2] : '•';
      blocks.push(block('list', item[3], blocks.length, Math.min(4, Math.floor(item[1].length / 2)), marker)); i++; continue;
    }
    if (/^ {0,3}>/.test(line)) {
      const quoted: string[] = [];
      while (i < lines.length && /^ {0,3}>/.test(lines[i])) quoted.push(lines[i++].replace(/^ {0,3}> ?/, ''));
      blocks.push(block('quote', quoted.join('\n'), blocks.length)); continue;
    }
    const paragraph: string[] = [line];
    i++;
    while (i < lines.length && !startsBlock(lines, i)) paragraph.push(lines[i++]);
    blocks.push(block('paragraph', paragraph.join('\n'), blocks.length));
  }
  if (i < lines.length || content.length > MAX_PARSE) {
    const remaining = (i < lines.length ? lines.slice(i).join('\n') : '') + content.slice(MAX_PARSE);
    if (remaining) blocks.push(block('plain', remaining, blocks.length));
  }
  return blocks;
}
export function parseMarkdown(content: string, streaming: boolean = false): MarkdownBlock[] {
  if (!content) return [];
  if (streaming) {
    if (streamText === content) return streamBlocks;
    streamText = content;
    streamBlocks = parse(content, true);
    return streamBlocks;
  }
  const existing = cache.get(content);
  if (existing) return existing;
  const result = parse(content, false);
  if (content.length <= MAX_PARSE) {
    if (cache.size >= CACHE_SIZE) {
      const first = cache.keys().next();
      if (!first.done) cache.delete(first.value);
    }
    cache.set(content, result);
  }
  if (streamText === content) { streamText = ''; streamBlocks = []; }
  return result;
}
