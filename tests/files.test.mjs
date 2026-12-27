import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { test } from 'node:test';
import { deflateRawSync, constants, crc32 } from 'node:zlib';
registerHooks({ resolve(specifier, context, next) {
  if (specifier === './Safety') return next('./Safety.ts', context);
  return next(specifier, context);
} });
const { safeParts, encodeUtf8, replaceOnce } = await import('../entry/src/main/ets/files/Safety.ts');
const { makeDocx, makeXlsx, readStoredOffice, extractOfficeText, inflateRaw, extractSharedStrings } = await import('../entry/src/main/ets/files/Office.ts');
function unzipStored(bytes) {
  const buffer = Buffer.from(bytes);
  const data = new Map();
  let offset = 0;
  while (buffer.readUInt32LE(offset) === 0x04034b50) {
    assert.equal(buffer.readUInt16LE(offset + 8), 0);
    const size = buffer.readUInt32LE(offset + 18);
    const nameLength = buffer.readUInt16LE(offset + 26);
    const extraLength = buffer.readUInt16LE(offset + 28);
    const name = buffer.subarray(offset + 30, offset + 30 + nameLength).toString();
    const start = offset + 30 + nameLength + extraLength;
    data.set(name, buffer.subarray(start, start + size).toString());
    offset = start + size;
  }
  assert.equal(buffer.readUInt32LE(offset), 0x02014b50);
  assert.equal(buffer.readUInt32LE(buffer.length - 22), 0x06054b50);
  assert.equal(buffer.readUInt16LE(buffer.length - 12), data.size);
  return data;
}
test('paths and protected filenames', () => {
  assert.deepEqual(safeParts('.'), []);
  assert.deepEqual(safeParts('报告/一月.csv'), ['报告', '一月.csv']);
  for (const path of ['../a', '/etc', 'C:\\test', 'a/../b', 'a//b', '.env', 'x/.git/a', 'a%2fb', 'my.key', 'secrets.json', 'a\x00b']) assert.throws(() => safeParts(path));
});
test('encoding and exact edits', () => {
  for (const value of ['', 'hello 中文 😀', '\ud800', 'é']) assert.deepEqual(Buffer.from(encodeUtf8(value)), Buffer.from(value));
  assert.equal(replaceOnce('hello 世界', '世界', '中国'), 'hello 中国');
  assert.throws(() => replaceOnce('aaaa', 'aa', 'b'));
  assert.throws(() => replaceOnce('hello', 'missing', 'other'));
});
test('word document has valid stored package structure and escapes XML', () => {
  const entries = unzipStored(makeDocx('计划 & 目标', ['<工作>', '中文']));
  assert.match(entries.get('word/document.xml'), /计划 &amp; 目标/);
  assert.match(entries.get('word/document.xml'), /&lt;工作&gt;/);
  assert.ok(entries.has('[Content_Types].xml'));
  assert.throws(() => makeDocx(2, []));
});
test('xlsx uses typed cells and literal formula strings', () => {
  const entries = unzipStored(makeXlsx('工作计划', [['名称', 23, true, null], ['=1+2', '中文']]));
  const sheet = entries.get('xl/worksheets/sheet1.xml');
  assert.match(sheet, /<c r="B1"><v>23<\/v>/);
  assert.match(sheet, /<c r="C1" t="b"><v>1<\/v>/);
  assert.match(sheet, /t="inlineStr".*=1\+2/);
  assert.doesNotMatch(sheet, /<f>/);
  assert.throws(() => makeXlsx('bad:name', []));
});

test('generated Office files can be read without extracting paths', () => {
  const doc = makeDocx('标题', ['<文字 & 符号>']);
  const content = Buffer.from(readStoredOffice(doc, 'word/document.xml')).toString();
  assert.equal(extractOfficeText(content, true), '标题\n<文字 & 符号>');
  const xlsx = makeXlsx('工作', [['甲', 3], [null, '乙']]);
  const xml = Buffer.from(readStoredOffice(xlsx, 'xl/worksheets/sheet1.xml')).toString();
  assert.equal(extractOfficeText(xml, false), 'A1: 甲\tB1: 3\nB2: 乙');
  assert.throws(() => readStoredOffice(doc, '../anything'));
});

test('DEFLATE handles stored, fixed, dynamic, and overlapping matches', () => {
  const content = Buffer.from('内容与重复 data '.repeat(5000));
  for (const options of [{level: 0}, {strategy: constants.Z_FIXED}, {level: 9}]) {
    const compressed = deflateRawSync(content, options);
    assert.deepEqual(Buffer.from(inflateRaw(compressed, content.length)), content);
    assert.throws(() => inflateRaw(compressed, content.length - 1));
    assert.throws(() => inflateRaw(compressed.subarray(0, compressed.length - 1), content.length));
  }
  assert.throws(() => inflateRaw(new Uint8Array(), 2 * 1024 * 1024 + 1));
});
test('shared string references and entity declarations', () => {
  const data = extractSharedStrings('<sst><si><t>hello &amp; 世界</t></si></sst>');
  assert.equal(extractOfficeText('<row r="1"><c r="B1" t="s"><v>0</v></c></row>', false, data), 'B1: hello & 世界');
  assert.throws(() => extractOfficeText('<!DOCTYPE x [<!ENTITY a SYSTEM "file:///etc/passwd">]>', true));
});

test('decimal and hex XML references from independent office writers decode only once', () => {
  const input = '<row><c r="A1" t="inlineStr"><is><t>&#27979;&#x8bd5; &amp; &#x1f33f; &amp;#65;</t></is></c></row>';
  assert.equal(extractOfficeText(input, false), 'A1: 测试 & 🌿 &#65;');
  assert.deepEqual(extractSharedStrings('<si><t>&#xD800;&#99999999;</t></si>'), ['��']);
});

function compressedZip(name, content) {
  const filename = Buffer.from(name);
  const data = Buffer.from(content);
  const compressed = deflateRawSync(data);
  const crc = crc32(data);
  const local = Buffer.alloc(30);
  local.writeUInt32LE(0x04034b50); local.writeUInt16LE(20, 4);
  local.writeUInt16LE(8, 6); local.writeUInt16LE(8, 8);
  const descriptor = Buffer.alloc(16);
  descriptor.writeUInt32LE(0x08074b50); descriptor.writeUInt32LE(crc, 4);
  descriptor.writeUInt32LE(compressed.length, 8); descriptor.writeUInt32LE(data.length, 12);
  const central = Buffer.alloc(46);
  central.writeUInt32LE(0x02014b50); central.writeUInt16LE(20, 6);
  central.writeUInt16LE(8, 8); central.writeUInt16LE(8, 10);
  central.writeUInt32LE(crc, 16); central.writeUInt32LE(compressed.length, 20);
  central.writeUInt32LE(data.length, 24); central.writeUInt16LE(filename.length, 28);
  local.writeUInt16LE(filename.length, 26);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50); end.writeUInt16LE(1, 8); end.writeUInt16LE(1, 10);
  end.writeUInt32LE(central.length + filename.length, 12);
  end.writeUInt32LE(local.length + filename.length + compressed.length + descriptor.length, 16);
  return Buffer.concat([local, filename, compressed, descriptor, central, filename, end]);
}
test('compressed ZIP members using data descriptors, limits, CRC', () => {
  const xml = '<w:p><w:r><w:t>你好</w:t></w:r></w:p>';
  const name = 'word/document.xml';
  const archive = compressedZip(name, xml);
  assert.equal(Buffer.from(readStoredOffice(archive, name)).toString(), xml);
  assert.throws(() => readStoredOffice(archive, '../secret'));
  const offset = archive.readUInt32LE(archive.length - 6);
  const corrupt = Buffer.from(archive);
  corrupt.writeUInt32LE(0, offset + 16);
  assert.throws(() => readStoredOffice(corrupt, name), /CRC/);
  corrupt.writeUInt32LE(2 * 1024 * 1024 + 1, offset + 24);
  assert.throws(() => readStoredOffice(corrupt, name), /超限/);
});
