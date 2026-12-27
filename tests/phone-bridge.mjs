import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';

const platform = {};
globalThis.canIUse = () => true;
globalThis.__phoneBridgeMocks = platform;
const mockUrl = 'data:text/javascript,' + encodeURIComponent(`
  export const common = {}, Want = {};
  export const calendarManager = {}, fileIo = {}, textToSpeech = {}, textRecognition = {};
  export const image = {}, photoAccessHelper = {}, systemShare = {};
  Object.assign(globalThis.__phoneBridgeMocks, {
    calendarManager, fileIo, textToSpeech, textRecognition, image, photoAccessHelper, systemShare
  });
`);
registerHooks({
  resolve(specifier, context, next) {
    if (specifier.startsWith('@kit.')) return { url: mockUrl, shortCircuit: true };
    if (specifier === './PhoneInput') return next('./PhoneInput.ets', context);
    return next(specifier, context);
  },
  load(url, context, next) {
    if (url.endsWith('/PhoneInput.ets') || url.endsWith('/PhoneBridge.ets')) {
      const source = stripTypeScriptTypes(readFileSync(new URL(url), 'utf8'));
      return { format: 'module', source, shortCircuit: true };
    }
    return next(url, context);
  }
});

const bridge = await import('../entry/src/main/ets/platform/PhoneBridge.ets');
const { PHONE_TEXT_LIMIT, PhoneInputQueue, readSharedText } =
  await import('../entry/src/main/ets/platform/PhoneInput.ets');

test('accepts only text and links and bounds external text without splitting surrogate pairs', () => {
  const text = '行程安排';
  const record = { utd: 'general.plain-text', content: text };
  assert.deepEqual(readSharedText([record]), { kind: 'share', text });
  assert.deepEqual(readSharedText([{ utd: 'general.hyperlink', content: 'https://example.test/a' }]),
    { kind: 'share', text: 'https://example.test/a' });
  assert.deepEqual(readSharedText([], 'https://example.test/b'), { kind: 'share', text: 'https://example.test/b' });
  assert.equal(readSharedText([{ utd: 'general.html', content: '<b>HTML</b>' }], 'file://media/secret'), undefined);
  assert.equal(readSharedText([{ ...record, content: 42 }], 'javascript:alert(1)'), undefined);
  assert.equal(readSharedText([], 'https://example.test/' + 'x'.repeat(PHONE_TEXT_LIMIT)), undefined);
  const huge = readSharedText([{ ...record, content: '🗓️'.repeat(PHONE_TEXT_LIMIT) }]);
  assert.ok(huge.text.length <= PHONE_TEXT_LIMIT);
  assert.ok(huge.text.isWellFormed());
  assert.match(huge.text, /已截断/);
});

test('queues at most four cold inputs and supports unsubscription during delivery', () => {
  const queue = new PhoneInputQueue();
  for (let index = 0; index < 6; index++) queue.push({ kind: 'share', text: String(index) });
  const delivered = [];
  queue.listen(input => { delivered.push(input.text); queue.unlisten(); });
  assert.deepEqual(delivered, ['2']);
  queue.listen(input => delivered.push(input.text));
  assert.deepEqual(delivered, ['2', '3', '4', '5']);
  queue.clear();
  queue.push({ kind: 'new', text: '' });
  assert.deepEqual(delivered, ['2', '3', '4', '5']);
});

test('receives share data and allows only the configured shortcut values', async () => {
  const inputs = [];
  bridge.receivePhoneWant({ parameters: { 'hagent.shortcut': 'todos' } });
  bridge.receivePhoneWant({ parameters: { 'hagent.shortcut': 'https://example.test' } });
  bridge.receivePhoneWant({ parameters: { 'hagent.shortcut': { text: 'new' } } });
  bridge.listenPhoneInput(input => inputs.push(input));
  platform.systemShare.getSharedData = async () => ({ getRecords: () => [
    { utd: 'general.image', uri: 'file://media/secret' },
    { utd: 'general.plain-text', content: '带入的文字' }
  ] });
  bridge.receivePhoneWant({ action: 'ohos.want.action.sendData', parameters: { 'hagent.shortcut': 'new' } });
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(inputs, [{ kind: 'todos', text: '' }, { kind: 'share', text: '带入的文字' }]);
  platform.systemShare.getSharedData = async () => { throw new Error('private launch details'); };
  bridge.receivePhoneWant({ action: 'ohos.want.action.sendData', uri: 'https://example.test/fallback' });
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(inputs.at(-1), { kind: 'share', text: 'https://example.test/fallback' });
  bridge.clearPhoneInput();
});

test('shares using only the system panel and sanitizes failures', async () => {
  const shown = [];
  platform.systemShare.SelectionMode = { SINGLE: 0 };
  platform.systemShare.SharedData = class { constructor(record) { this.record = record; } };
  platform.systemShare.ShareController = class {
    constructor(data) { this.data = data; }
    async show(context, options) { shown.push({ context, options, record: this.data.record }); }
  };
  const context = {};
  await bridge.shareText(context, '整理结果');
  assert.deepEqual(shown, [{ context, options: { selectionMode: 0 },
    record: { utd: 'general.plain-text', content: '整理结果' } }]);
  await assert.rejects(bridge.shareText(context, 'x'.repeat(40001)), /内容过长/);
  platform.systemShare.ShareController = class { constructor() { throw new Error('private share details'); } };
  await assert.rejects(bridge.shareText(context, '整理结果'), { message: '无法打开系统分享面板，可以复制文字后分享。' });
});

test('calendar reports only a positive ID as saved and rejects impossible timestamps', async () => {
  const start = 1798250400000;
  const end = start + 60000;
  let eventId = 56;
  platform.calendarManager.EventType = { NORMAL: 0 };
  platform.calendarManager.getCalendarManager = () => ({ editEvent: async event => {
    assert.deepEqual(event, { type: 0, title: '会议', startTime: start, endTime: end, description: '备注' });
    return eventId;
  } });
  assert.equal(await bridge.editCalendar({}, ' 会议 ', start, end, '备注'), true);
  eventId = -1;
  assert.equal(await bridge.editCalendar({}, '会议', start, end, '备注'), false);
  for (const unknown of [undefined, 0, Infinity, 1.5]) {
    eventId = unknown;
    await assert.rejects(bridge.editCalendar({}, '会议', start, end, '备注'), /未返回保存结果/);
  }
  await assert.rejects(bridge.editCalendar({}, '会议', end, start, '备注'), /结束时间/);
});

test('OCR decodes only a bounded selected image and releases every acquired resource', async () => {
  let photoUris = [];
  let recognized = ' 有效识别结果 ';
  let bytes = 1024;
  let decodedBytes = 4 * 1024 * 1024;
  const released = [];
  platform.photoAccessHelper.PhotoViewMIMETypes = { IMAGE_TYPE: 'image/*' };
  platform.photoAccessHelper.PhotoSelectOptions = class {};
  platform.photoAccessHelper.PhotoViewPicker = class {
    async select(options) {
      assert.equal(options.MIMEType, 'image/*');
      assert.equal(options.maxSelectNumber, 1);
      return { photoUris };
    }
  };
  platform.fileIo.OpenMode = { READ_ONLY: 0 };
  platform.fileIo.open = async (uri, mode) => {
    assert.equal(uri, 'file://media/selected');
    assert.equal(mode, 0);
    return { fd: 1 };
  };
  platform.fileIo.close = async () => { released.push('file'); };
  platform.fileIo.stat = async () => ({ size: bytes });
  platform.image.PixelMapFormat = { RGBA_8888: 3 };
  platform.image.DecodingDynamicRange = { SDR: 1 };
  platform.image.createImageSource = () => ({
    getImageInfo: async () => ({ size: { width: 4000, height: 3000 } }),
    createPixelMap: async options => {
      assert.ok(options.desiredSize.width * options.desiredSize.height <= 4 * 1024 * 1024);
      assert.ok(options.desiredSize.width <= 3072);
      assert.equal(options.desiredPixelFormat, 3);
      assert.equal(options.desiredDynamicRange, 1);
      return {
        getPixelBytesNumber: () => decodedBytes,
        release: async () => { released.push('pixelMap'); }
      };
    },
    release: async () => { released.push('source'); }
  });
  platform.textRecognition.init = async () => true;
  platform.textRecognition.release = async () => { released.push('ocr'); };
  platform.textRecognition.recognizeText = async () => ({ value: recognized });
  assert.equal(await bridge.pickText({}), '');
  assert.deepEqual(released, []);
  photoUris = ['file://media/selected'];
  assert.equal(await bridge.pickText({}), '有效识别结果');
  assert.deepEqual(released.splice(0), ['ocr', 'pixelMap', 'source', 'file']);
  recognized = '  ';
  await assert.rejects(bridge.pickText({}), /没有识别出文字/);
  assert.deepEqual(released.splice(0), ['ocr', 'pixelMap', 'source', 'file']);
  decodedBytes = 17 * 1024 * 1024;
  await assert.rejects(bridge.pickText({}), /解码后的图片过大/);
  assert.deepEqual(released.splice(0), ['pixelMap', 'source', 'file']);
  bytes = 32 * 1024 * 1024 + 1;
  await assert.rejects(bridge.pickText({}), /图片文件过大/);
  assert.deepEqual(released, ['file']);
});

test('Chinese speech uses the offline engine and handles completion, failure, and stop during startup', async () => {
  let listener;
  let requestId;
  let finished = 0;
  let shutdowns = 0;
  const engine = {
    setListener(value) { listener = value; },
    speak(text, options) { assert.equal(text, '你好'); requestId = options.requestId; },
    stop() {},
    shutdown() { shutdowns++; }
  };
  platform.textToSpeech.createEngine = async options => {
    assert.deepEqual(options, { language: 'zh-CN', person: 13, online: 1 });
    return engine;
  };
  const done = () => finished++;
  const playing = bridge.speakText('你好', done);
  await new Promise(resolve => setImmediate(resolve));
  listener.onComplete(requestId, { type: 0 });
  assert.equal(finished, 0);
  listener.onComplete(requestId, { type: 1 });
  await playing;
  assert.equal(finished, 1);
  const failing = bridge.speakText('你好', done);
  await new Promise(resolve => setImmediate(resolve));
  listener.onError(requestId, 42, 'private device details');
  await assert.rejects(failing, { message: '这台设备的离线中文播报暂不可用。' });
  assert.equal(finished, 2);

  let completeStartup;
  platform.textToSpeech.createEngine = () => new Promise(resolve => { completeStartup = resolve; });
  requestId = undefined;
  const canceled = bridge.speakText('你好', done);
  const replacement = bridge.speakText('你好', done);
  bridge.stopSpeaking();
  await canceled;
  await replacement;
  completeStartup(engine);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(requestId, undefined);
  assert.equal(shutdowns, 3);
  assert.equal(finished, 4);
});
