import { common, Want } from '@kit.AbilityKit';
import { calendarManager } from '@kit.CalendarKit';
import { fileIo } from '@kit.CoreFileKit';
import { textToSpeech } from '@kit.CoreSpeechKit';
import { textRecognition } from '@kit.CoreVisionKit';
import { image } from '@kit.ImageKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { systemShare } from '@kit.ShareKit';
import {
  isShareAction, MAX_SHARE_RECORDS, PhoneInputQueue, PHONE_TEXT_LIMIT, readSharedPayload, readShortcut
} from './PhoneInput';
import type { PhoneInput, SharedTextRecord } from './PhoneInput';

export type { PhoneInput } from './PhoneInput';

const phoneInputs = new PhoneInputQueue();
const MAX_SHARE_REQUESTS = 4;
const SHORTCUT_KEY = 'hagent.shortcut';
let inputGeneration = 0;
let shareRequests = 0;

export function listenPhoneInput(listener: (input: PhoneInput) => void): void {
  phoneInputs.listen(listener);
}

export function unlistenPhoneInput(): void {
  phoneInputs.unlisten();
}

export function receivePhoneWant(want: Want): void {
  if (isShareAction(want.action)) {
    if (shareRequests >= MAX_SHARE_REQUESTS) return;
    shareRequests++;
    void receiveShare(want, inputGeneration);
    return;
  }
  const shortcut = want.parameters?.[SHORTCUT_KEY];
  if (typeof shortcut !== 'string') return;
  const input = readShortcut(shortcut);
  if (input !== undefined) phoneInputs.push(input);
}

async function receiveShare(want: Want, generation: number): Promise<void> {
  const records: SharedTextRecord[] = [];
  try {
    if (canIUse('SystemCapability.Collaboration.SystemShare')) {
      const shared = await systemShare.getSharedData(want);
      const available = shared.getRecords();
      for (let index = 0; index < Math.min(available.length, MAX_SHARE_RECORDS); index++) {
        const record = available[index];
        records.push({
          utd: record.utd,
          content: record.content,
          uri: record.uri,
          title: record.title
        });
      }
    }
  } catch (_) {
    // Some senders supply an HTTP link directly in Want.uri.
  } finally {
    if (generation === inputGeneration) {
      shareRequests--;
      const input = readSharedPayload(records, want.uri);
      if (input !== undefined) phoneInputs.push(input);
    }
  }
}

export function clearPhoneInput(): void {
  inputGeneration++;
  shareRequests = 0;
  phoneInputs.clear();
}

export async function shareText(context: common.UIAbilityContext, text: string): Promise<void> {
  if (text.length > 40000) throw new Error('内容过长，请分段分享。');
  if (text.trim().length === 0) throw new Error('没有可分享的文字。');
  try {
    if (!canIUse('SystemCapability.Collaboration.SystemShare')) throw new Error();
    const data = new systemShare.SharedData({ utd: 'general.plain-text', content: text });
    const controller = new systemShare.ShareController(data);
    await controller.show(context, { selectionMode: systemShare.SelectionMode.SINGLE });
  } catch (_) {
    throw new Error('无法打开系统分享面板，可以复制文字后分享。');
  }
}

const MAX_IMAGE_BYTES = 32 * 1024 * 1024;
const MAX_SOURCE_PIXELS = 24 * 1024 * 1024;
const MAX_DECODE_EDGE = 3072;
const MAX_DECODE_PIXELS = 4 * 1024 * 1024;
let pickingText = false;

export async function pickText(_context: common.UIAbilityContext): Promise<string> {
  if (pickingText) throw new Error('正在提取图片文字，请稍候。');
  pickingText = true;
  let selectedFile: fileIo.File | undefined;
  let source: image.ImageSource | undefined;
  let pixelMap: image.PixelMap | undefined;
  let ocrInitialized = false;
  let failure = '这台设备暂不支持图片提字，可以手动粘贴文字。';
  try {
    if (!canIUse('SystemCapability.AI.OCR.TextRecognition')) throw new Error();
    failure = '无法打开系统相册，请稍后重试。';
    const options = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    options.maxSelectNumber = 1;
    const picked = await new photoAccessHelper.PhotoViewPicker().select(options);
    if (picked.photoUris.length === 0) return '';

    failure = '无法读取所选图片，请重新选择。';
    selectedFile = await fileIo.open(picked.photoUris[0], fileIo.OpenMode.READ_ONLY);
    const stat = await fileIo.stat(selectedFile.fd);
    if (stat.size > MAX_IMAGE_BYTES) {
      failure = '图片文件过大，请裁剪图片后重试。';
      throw new Error();
    }
    source = image.createImageSource(selectedFile.fd);
    const size = (await source.getImageInfo()).size;
    if (size.width < 1 || size.height < 1) throw new Error();
    if (size.width * size.height > MAX_SOURCE_PIXELS) {
      failure = '图片分辨率过高，请裁剪图片后重试。';
      throw new Error();
    }
    const scale = Math.min(1, MAX_DECODE_EDGE / Math.max(size.width, size.height),
      Math.sqrt(MAX_DECODE_PIXELS / (size.width * size.height)));
    const width = Math.floor(size.width * scale);
    const height = Math.floor(size.height * scale);
    if (width < 32 || height < 32) {
      failure = '图片太窄或太小，请选择较清晰的图片。';
      throw new Error();
    }
    pixelMap = await source.createPixelMap({
      desiredSize: { width: width, height: height },
      desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
      desiredDynamicRange: image.DecodingDynamicRange.SDR
    });
    const decodedBytes = pixelMap.getPixelBytesNumber();
    if (decodedBytes > 4 * MAX_DECODE_PIXELS) {
      failure = '解码后的图片过大，请裁剪图片后重试。';
      throw new Error();
    }

    failure = '这台设备的图片提字暂不可用，可以手动粘贴文字。';
    ocrInitialized = await textRecognition.init();
    if (!ocrInitialized) throw new Error();
    failure = '图片提字失败，请换一张清晰的图片重试。';
    const result = await textRecognition.recognizeText({ pixelMap: pixelMap });
    const recognized = result.value.trim();
    if (recognized.length === 0) {
      failure = '没有识别出文字，请换一张清晰的图片重试。';
      throw new Error();
    }
    if (recognized.length > PHONE_TEXT_LIMIT) {
      failure = '识别出的文字过多，请裁剪图片后分次提取。';
      throw new Error();
    }
    return recognized;
  } catch (_) {
    throw new Error(failure);
  } finally {
    if (ocrInitialized) {
      try { await textRecognition.release(); } catch (_) { }
    }
    if (pixelMap !== undefined) {
      try { await pixelMap.release(); } catch (_) { }
    }
    if (source !== undefined) {
      try { await source.release(); } catch (_) { }
    }
    if (selectedFile !== undefined) {
      try { await fileIo.close(selectedFile); } catch (_) { }
    }
    pickingText = false;
  }
}

export async function editCalendar(context: common.UIAbilityContext, title: string, start: number,
  end: number, notes: string): Promise<boolean> {
  const eventTitle = title.trim();
  if (eventTitle.length === 0 || eventTitle.length > 5000 || notes.length > 5000) {
    throw new Error('请填写日程标题。标题和备注各最多五千字。');
  }
  if (!Number.isSafeInteger(start) || !Number.isSafeInteger(end) || start >= end ||
      !Number.isFinite(new Date(start).getTime()) || !Number.isFinite(new Date(end).getTime())) {
    throw new Error('请检查日程时间，结束时间必须晚于开始时间。');
  }
  let result: number;
  try {
    if (!canIUse('SystemCapability.Applications.CalendarData')) throw new Error();
    const manager = calendarManager.getCalendarManager(context);
    result = await manager.editEvent({
      type: calendarManager.EventType.NORMAL,
      title: eventTitle,
      startTime: start,
      endTime: end,
      description: notes
    });
  } catch (_) {
    throw new Error('系统日历暂不可用，无法确认日程是否保存。');
  }
  if (!Number.isSafeInteger(result) || result === 0) {
    throw new Error('系统日历未返回保存结果，请在日历中查看。');
  }
  return result > 0;
}

interface SpeechRequest {
  id: string;
  finished: () => void;
  resolve: () => void;
  reject: (error: Error) => void;
}

const SPEECH_UNAVAILABLE = '这台设备的离线中文播报暂不可用。';
let speechId = 0;
let speechRequest: SpeechRequest | undefined;
let speechEngine: textToSpeech.TextToSpeechEngine | undefined;
let speechOpening: Promise<void> | undefined;

export async function speakText(text: string, finished: () => void): Promise<void> {
  stopSpeaking();
  const spokenText = text.trim();
  const id = `hagent${++speechId}`;
  return new Promise<void>((resolve, reject) => {
    const request: SpeechRequest = { id, finished, resolve, reject };
    speechRequest = request;
    if (spokenText.length === 0 || spokenText.length > 10000) {
      finishSpeech(id, spokenText.length === 0 ? '没有可播报的文字。' : '内容过长，请分段播报。');
      return;
    }
    void startSpeech(request, spokenText);
  });
}

async function startSpeech(request: SpeechRequest, text: string): Promise<void> {
  const id = request.id;
  try {
    if (!canIUse('SystemCapability.AI.TextToSpeech')) throw new Error();
    let opening = speechOpening;
    if (opening === undefined) {
      opening = openSpeechEngine();
      speechOpening = opening;
    }
    await opening;
    if (speechRequest?.id !== id) return;
    const engine = speechEngine;
    if (engine === undefined) throw new Error();
    const listener: textToSpeech.SpeakListener = {
      onStart: (_requestId: string, _response: textToSpeech.StartResponse): void => {},
      onComplete: (requestId: string, response: textToSpeech.CompleteResponse): void => {
        if (requestId === id && response.type === 1) finishSpeech(id);
      },
      onStop: (requestId: string, _response: textToSpeech.StopResponse): void => {
        if (requestId === id) finishSpeech(id);
      },
      onError: (_requestId: string, _code: number, _message: string): void => {
        finishSpeech(id, SPEECH_UNAVAILABLE);
      }
    };
    engine.setListener(listener);
    engine.speak(text, { requestId: id });
  } catch (_) {
    finishSpeech(id, SPEECH_UNAVAILABLE);
  }
}

function openSpeechEngine(): Promise<void> {
  return textToSpeech.createEngine({ language: 'zh-CN', person: 13, online: 1 }).then((engine) => {
    speechOpening = undefined;
    if (speechRequest === undefined) closeSpeechEngine(engine, false);
    else speechEngine = engine;
  }, () => {
    speechOpening = undefined;
    throw new Error(SPEECH_UNAVAILABLE);
  });
}

function closeSpeechEngine(engine: textToSpeech.TextToSpeechEngine, stop: boolean): void {
  if (stop) {
    try { engine.stop(); } catch (_) { }
  }
  try { engine.shutdown(); } catch (_) { }
}

function finishSpeech(id: string, failure?: string, stop: boolean = false): void {
  const request = speechRequest;
  if (request === undefined || request.id !== id) return;
  speechRequest = undefined;
  const engine = speechEngine;
  speechEngine = undefined;
  if (engine !== undefined) closeSpeechEngine(engine, stop);
  try { request.finished(); } catch (_) { }
  if (failure === undefined) request.resolve();
  else request.reject(new Error(failure));
}

export function stopSpeaking(): void {
  const request = speechRequest;
  if (request !== undefined) finishSpeech(request.id, undefined, true);
}
