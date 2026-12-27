import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';

const phoneInputSource = stripTypeScriptTypes(
  readFileSync(new URL('../entry/src/main/ets/platform/PhoneInput.ets', import.meta.url), 'utf8')
);
const { readSharedPayload, readShortcut } = await import(
  'data:text/javascript,' + encodeURIComponent(phoneInputSource)
);

test('readSharedPayload prioritizes text when both image thumbnail and plain-text exist', () => {
  const result = readSharedPayload([
    { utd: 'general.image', uri: 'file://a.jpg' },
    { utd: 'general.plain-text', content: 'hello' }
  ]);
  assert.deepEqual(result, { kind: 'share', text: 'hello' });
});

test('readSharedPayload accepts standalone shared images', () => {
  const jpeg = readSharedPayload([{ utd: 'general.jpeg', uri: 'file://media/photo_01.jpg' }]);
  assert.deepEqual(jpeg, { kind: 'share-image', text: 'photo_01.jpg', uri: 'file://media/photo_01.jpg' });

  const png = readSharedPayload([{ utd: 'general.png', uri: 'file://media/shot.png', title: '截图' }]);
  assert.deepEqual(png, { kind: 'share-image', text: '截图', uri: 'file://media/shot.png' });
});

test('readSharedPayload accepts standalone shared documents and .hagent.zip bundles', () => {
  const pdf = readSharedPayload([{ utd: 'com.adobe.pdf', uri: 'file://docs/report.pdf' }]);
  assert.deepEqual(pdf, { kind: 'share-file', text: 'report.pdf', uri: 'file://docs/report.pdf' });

  const docx = readSharedPayload([{
    utd: 'org.openxmlformats.wordprocessingml.document',
    uri: 'file://docs/notes.docx'
  }]);
  assert.deepEqual(docx, { kind: 'share-file', text: 'notes.docx', uri: 'file://docs/notes.docx' });

  const xlsx = readSharedPayload([{
    utd: 'org.openxmlformats.spreadsheetml.sheet',
    uri: 'file://docs/budget.xlsx'
  }]);
  assert.deepEqual(xlsx, { kind: 'share-file', text: 'budget.xlsx', uri: 'file://docs/budget.xlsx' });

  const pptx = readSharedPayload([{
    utd: 'org.openxmlformats.presentationml.presentation',
    uri: 'file://docs/deck.pptx'
  }]);
  assert.deepEqual(pptx, { kind: 'share-file', text: 'deck.pptx', uri: 'file://docs/deck.pptx' });

  const bundle = readSharedPayload([{ utd: 'general.file', uri: 'file://downloads/backup.hagent.zip' }]);
  assert.deepEqual(bundle, {
    kind: 'share-bundle',
    text: 'backup.hagent.zip',
    uri: 'file://downloads/backup.hagent.zip'
  });
});

test('readSharedPayload rejects unsafe non-file URIs and control characters', () => {
  assert.equal(readSharedPayload([{ utd: 'general.jpeg', uri: 'javascript:alert(1)' }]), undefined);
  assert.equal(readSharedPayload([{ utd: 'com.adobe.pdf', uri: 'content://media/external/1' }]), undefined);
  assert.equal(readSharedPayload([{ utd: 'general.png', uri: '' }]), undefined);
  assert.equal(readSharedPayload([{ utd: 'general.png', uri: 'file://bad\nname.png' }]), undefined);
});

test('readShortcut recognizes voice alongside existing shortcuts', () => {
  assert.deepEqual(readShortcut('todos'), { kind: 'todos', text: '' });
  assert.deepEqual(readShortcut('ocr'), { kind: 'ocr', text: '' });
  assert.deepEqual(readShortcut('new'), { kind: 'new', text: '' });
  assert.deepEqual(readShortcut('voice'), { kind: 'voice', text: '' });
  assert.equal(readShortcut('unknown'), undefined);
});
