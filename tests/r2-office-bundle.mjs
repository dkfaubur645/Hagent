import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { test } from 'node:test';
import { deflateSync } from 'node:zlib';

registerHooks({
  resolve(specifier, context, next) {
    if (specifier === './Safety') return next('./Safety.ts', context);
    return next(specifier, context);
  }
});

const {
  makeXlsx,
  zipBinary,
  listZipEntries,
  extractXlsxWorkbookText,
  extractPptxText,
  extractPdfText,
  packHagentBundle,
  unpackHagentBundle
} = await import('../entry/src/main/ets/files/Office.ts');
const { isMobileFile, MOBILE_SUFFIXES } = await import('../entry/src/main/ets/files/MobilePolicy.ts');
const { encodeUtf8 } = await import('../entry/src/main/ets/files/Safety.ts');

test('MobilePolicy allows pptx and pdf', () => {
  assert.match(MOBILE_SUFFIXES, /\.pptx/);
  assert.match(MOBILE_SUFFIXES, /\.pdf/);
  assert.equal(isMobileFile('deck.pptx'), true);
  assert.equal(isMobileFile('report.PDF'), true);
  assert.equal(isMobileFile('malware.exe'), false);
});

test('extractXlsxWorkbookText preserves 1-sheet format and expands multi-sheet workbooks', () => {
  const single = makeXlsx('汇总', [['甲', 1], ['乙', 2]]);
  assert.equal(extractXlsxWorkbookText(single), 'A1: 甲\tB1: 1\nA2: 乙\tB2: 2');

  const multi = zipBinary([
    {
      path: 'xl/workbook.xml',
      data: encodeUtf8('<?xml version="1.0"?><workbook><sheets><sheet name="销售" sheetId="1" r:id="rId1"/><sheet name="利润" sheetId="2" r:id="rId2"/></sheets></workbook>')
    },
    {
      path: 'xl/_rels/workbook.xml.rels',
      data: encodeUtf8('<?xml version="1.0"?><Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Target="worksheets/sheet2.xml"/></Relationships>')
    },
    {
      path: 'xl/sharedStrings.xml',
      data: encodeUtf8('<?xml version="1.0"?><sst><si><t>总计</t></si></sst>')
    },
    {
      path: 'xl/worksheets/sheet1.xml',
      data: encodeUtf8('<?xml version="1.0"?><worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1"><v>100</v></c></row></sheetData></worksheet>')
    },
    {
      path: 'xl/worksheets/sheet2.xml',
      data: encodeUtf8('<?xml version="1.0"?><worksheet><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>净利</t></is></c><c r="B1"><v>25</v></c></row></sheetData></worksheet>')
    }
  ]);
  assert.equal(extractXlsxWorkbookText(multi), '[工作表: 销售]\nA1: 总计\tB1: 100\n\n[工作表: 利润]\nA1: 净利\tB1: 25');
});

test('extractPptxText extracts ordered slides and rejects XXE', () => {
  const pptx = zipBinary([
    {
      path: 'ppt/slides/slide2.xml',
      data: encodeUtf8('<?xml version="1.0"?><p:sld><a:p><a:r><a:t>第二页 &amp; 结论</a:t></a:r></a:p></p:sld>')
    },
    {
      path: 'ppt/slides/slide1.xml',
      data: encodeUtf8('<?xml version="1.0"?><p:sld><a:p><a:r><a:t>标题页</a:t></a:r></a:p><a:p><a:r><a:t>副标题</a:t></a:r></a:p></p:sld>')
    },
    {
      path: 'ppt/slides/slide10.xml',
      data: encodeUtf8('<?xml version="1.0"?><p:sld><a:p><a:r><a:t>第十页</a:t></a:r></a:p></p:sld>')
    }
  ]);
  assert.equal(listZipEntries(pptx).length, 3);
  assert.equal(extractPptxText(pptx), '[幻灯片 1]\n标题页\n副标题\n\n[幻灯片 2]\n第二页 & 结论\n\n[幻灯片 10]\n第十页');

  const xxe = zipBinary([
    {
      path: 'ppt/slides/slide1.xml',
      data: encodeUtf8('<!DOCTYPE x [<!ENTITY a SYSTEM "file:///etc/passwd">]><p:sld/>')
    }
  ]);
  assert.throws(() => extractPptxText(xxe), /禁止 XML DTD/);
});

test('extractPdfText handles uncompressed, FlateDecode, scanned fallback, and encrypted PDF', () => {
  const plainPdf = Buffer.from('%PDF-1.4\n1 0 obj\n<< /Length 40 >>\nstream\nBT (Hello World) Tj ET\nendstream\nendobj\n%%EOF', 'latin1');
  assert.equal(extractPdfText(new Uint8Array(plainPdf)), 'Hello World');

  const compressed = deflateSync(Buffer.from('BT (Compressed PDF) Tj 0 -12 Td (Line 2) Tj ET', 'latin1'));
  const flatePdf = Buffer.concat([
    Buffer.from('%PDF-1.4\n1 0 obj\n<< /Filter /FlateDecode /Length ' + compressed.length + ' >>\nstream\n', 'latin1'),
    compressed,
    Buffer.from('\nendstream\nendobj\n%%EOF', 'latin1')
  ]);
  assert.equal(extractPdfText(new Uint8Array(flatePdf)), 'Compressed PDF\nLine 2');

  const scannedPdf = Buffer.from('%PDF-1.4\n1 0 obj\n<< /Filter /DCTDecode /Length 4 >>\nstream\n1234\nendstream\nendobj\n%%EOF', 'latin1');
  assert.match(extractPdfText(new Uint8Array(scannedPdf)), /未检测到可提取文本层/);

  const encryptedPdf = Buffer.from('%PDF-1.4\n1 0 obj\n<< /Encrypt 2 0 R >>\nendobj\n%%EOF', 'latin1');
  assert.throws(() => extractPdfText(new Uint8Array(encryptedPdf)), /加密/);
});

test('packHagentBundle and unpackHagentBundle round-trip and reject path traversal', () => {
  const manifest = {
    version: 1,
    title: '跨设备任务',
    draft: '继续分析',
    turnsJson: '[]',
    steps: ['读取表格'],
    modelAddress: 'https://api.example.com/v1',
    modelId: 'gpt-test',
    chatOnly: false,
    files: []
  };
  const attachment = { path: 'attachments/notes.md', data: encodeUtf8('# 笔记\n内容') };
  const packed = packHagentBundle(manifest, [attachment]);
  const unpacked = unpackHagentBundle(packed);
  assert.equal(unpacked.manifest.title, '跨设备任务');
  assert.deepEqual(unpacked.manifest.files, ['attachments/notes.md']);
  assert.equal(unpacked.files.length, 1);
  assert.deepEqual(unpacked.files[0].data, attachment.data);

  assert.throws(() => packHagentBundle(manifest, [{ path: '../evil.txt', data: encodeUtf8('x') }]));
});
