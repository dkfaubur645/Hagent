import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { audio } from '@kit.AudioKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { calendarManager } from '@kit.CalendarKit';
import { fileIo } from '@kit.CoreFileKit';
import { speechRecognizer } from '@kit.CoreSpeechKit';
import { textRecognition } from '@kit.CoreVisionKit';
import { image } from '@kit.ImageKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { PHONE_TEXT_LIMIT } from './PhoneInput';

export interface VisionImageData {
  dataUrl: string;
  width: number;
  height: number;
  bytes: number;
  label: string;
}

const MAX_VISION_SOURCE_BYTES = 32 * 1024 * 1024;
const MAX_VISION_EDGE = 1280;
const MAX_VISION_PIXELS = 1280 * 1280;
const MAX_VISION_PACKED_BYTES = 768 * 1024;

const MAX_OCR_SOURCE_BYTES = 32 * 1024 * 1024;
const MAX_OCR_EDGE = 3072;
const MAX_OCR_PIXELS = 4 * 1024 * 1024;

export async function encodeImageUriForVision(uri: string, label: string = '图片'): Promise<VisionImageData> {
  let selectedFile: fileIo.File | undefined;
  let source: image.ImageSource | undefined;
  let pixelMap: image.PixelMap | undefined;
  let packer: image.ImagePacker | undefined;
  try {
    selectedFile = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    const stat = await fileIo.stat(selectedFile.fd);
    if (stat.size <= 0 || stat.size > MAX_VISION_SOURCE_BYTES) {
      throw new Error('图片文件过大或无效，请裁剪后重试。');
    }
    source = image.createImageSource(selectedFile.fd);
    const size = (await source.getImageInfo()).size;
    if (size.width < 1 || size.height < 1) {
      throw new Error('无法读取图片尺寸。');
    }
    const scale = Math.min(1, MAX_VISION_EDGE / Math.max(size.width, size.height),
      Math.sqrt(MAX_VISION_PIXELS / (size.width * size.height)));
    const width = Math.max(1, Math.floor(size.width * scale));
    const height = Math.max(1, Math.floor(size.height * scale));
    pixelMap = await source.createPixelMap({
      desiredSize: { width: width, height: height },
      desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
      desiredDynamicRange: image.DecodingDynamicRange.SDR
    });
    packer = image.createImagePacker();
    const packed: ArrayBuffer = await packer.packToData(pixelMap, {
      format: 'image/jpeg',
      quality: 80
    });
    if (packed.byteLength > MAX_VISION_PACKED_BYTES) {
      throw new Error('压缩后的图片仍然过大，请裁剪后重试。');
    }
    const helper = new util.Base64Helper();
    const b64 = helper.encodeToStringSync(new Uint8Array(packed));
    return {
      dataUrl: 'data:image/jpeg;base64,' + b64,
      width: width,
      height: height,
      bytes: packed.byteLength,
      label: label
    };
  } finally {
    if (packer !== undefined) {
      try { await packer.release(); } catch (_) { }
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
  }
}

export async function pickVisionImage(_context: common.UIAbilityContext): Promise<VisionImageData | undefined> {
  const options = new photoAccessHelper.PhotoSelectOptions();
  options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
  options.maxSelectNumber = 1;
  const picked = await new photoAccessHelper.PhotoViewPicker().select(options);
  if (picked.photoUris.length === 0) return undefined;
  return encodeImageUriForVision(picked.photoUris[0], '已选图片');
}

export async function recognizeImageUri(uri: string): Promise<string> {
  let selectedFile: fileIo.File | undefined;
  let source: image.ImageSource | undefined;
  let pixelMap: image.PixelMap | undefined;
  let ocrInitialized = false;
  let failure = '这台设备暂不支持图片提字，可以手动粘贴文字。';
  try {
    if (!canIUse('SystemCapability.AI.OCR.TextRecognition')) throw new Error();
    failure = '无法读取所分享的图片，请稍后重试。';
    selectedFile = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    const stat = await fileIo.stat(selectedFile.fd);
    if (stat.size <= 0 || stat.size > MAX_OCR_SOURCE_BYTES) {
      failure = '图片文件过大，请裁剪图片后重试。';
      throw new Error();
    }
    source = image.createImageSource(selectedFile.fd);
    const size = (await source.getImageInfo()).size;
    if (size.width < 1 || size.height < 1) throw new Error();
    const scale = Math.min(1, MAX_OCR_EDGE / Math.max(size.width, size.height),
      Math.sqrt(MAX_OCR_PIXELS / (size.width * size.height)));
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
  }
}

const VOICE_UNAVAILABLE = '这台设备暂不支持离线语音识别，请使用输入法语音输入。';
const MICROPHONE_DENIED = '未授予麦克风权限，无法使用语音输入。';
const PCM_FRAME_BYTES = 1280;

let voiceActive = false;
let voiceSessionSeq = 0;
let voiceSessionId = '';
let voiceEngine: speechRecognizer.SpeechRecognitionEngine | undefined;
let voiceCapturer: audio.AudioCapturer | undefined;
let voiceStoppedCallback: ((errorMessage: string) => void) | undefined;
let pcmRemainder: Uint8Array = new Uint8Array(0);

export function isVoiceInputActive(): boolean {
  return voiceActive;
}

function appendAndFlushPcm(buffer: ArrayBuffer, engine: speechRecognizer.SpeechRecognitionEngine, sessionId: string): void {
  const incoming = new Uint8Array(buffer);
  if (incoming.byteLength === 0) return;
  const combined = new Uint8Array(pcmRemainder.byteLength + incoming.byteLength);
  combined.set(pcmRemainder, 0);
  combined.set(incoming, pcmRemainder.byteLength);
  let offset = 0;
  while (offset + PCM_FRAME_BYTES <= combined.byteLength) {
    const frame = combined.slice(offset, offset + PCM_FRAME_BYTES);
    try {
      engine.writeAudio(sessionId, frame);
    } catch (_) {
      break;
    }
    offset += PCM_FRAME_BYTES;
  }
  pcmRemainder = combined.slice(offset);
}

async function releaseVoiceResources(cancel: boolean, errorMessage: string): Promise<void> {
  const wasActive = voiceActive;
  voiceActive = false;
  const sessionId = voiceSessionId;
  voiceSessionId = '';
  const capturer = voiceCapturer;
  voiceCapturer = undefined;
  const engine = voiceEngine;
  voiceEngine = undefined;
  const stopped = voiceStoppedCallback;
  voiceStoppedCallback = undefined;
  pcmRemainder = new Uint8Array(0);

  if (capturer !== undefined) {
    try { await capturer.stop(); } catch (_) { }
    try { await capturer.release(); } catch (_) { }
  }
  if (engine !== undefined) {
    if (sessionId.length > 0) {
      try {
        if (cancel) engine.cancel(sessionId);
        else engine.finish(sessionId);
      } catch (_) { }
    }
    try { engine.shutdown(); } catch (_) { }
  }
  if (wasActive && stopped !== undefined) {
    try { stopped(errorMessage); } catch (_) { }
  }
}

export async function startVoiceInput(
  context: common.UIAbilityContext,
  onText: (partial: string, isFinal: boolean) => void,
  onStopped: (errorMessage: string) => void
): Promise<void> {
  if (voiceActive) {
    await stopVoiceInput(true);
  }
  if (!canIUse('SystemCapability.AI.SpeechRecognizer')) {
    onStopped(VOICE_UNAVAILABLE);
    return;
  }
  let granted = false;
  try {
    const atManager = abilityAccessCtrl.createAtManager();
    const result = await atManager.requestPermissionsFromUser(context, ['ohos.permission.MICROPHONE']);
    granted = result.authResults.length > 0 && result.authResults[0] === 0;
  } catch (_) {
    granted = false;
  }
  if (!granted) {
    onStopped(MICROPHONE_DENIED);
    return;
  }

  const sessionId = `hagent_asr_${++voiceSessionSeq}`;
  voiceSessionId = sessionId;
  voiceStoppedCallback = onStopped;
  voiceActive = true;
  pcmRemainder = new Uint8Array(0);

  try {
    const engine = await speechRecognizer.createEngine({ language: 'zh-CN', online: 1 });
    voiceEngine = engine;
    const listener: speechRecognizer.RecognitionListener = {
      onStart: (_sid: string, _eventMessage: string): void => {},
      onEvent: (_sid: string, _eventCode: number, _eventMessage: string): void => {},
      onResult: (sid: string, result: speechRecognizer.SpeechRecognitionResult): void => {
        if (sid !== voiceSessionId) return;
        const text = result.result.trim();
        if (text.length > 0) {
          onText(text, result.isFinal);
        }
      },
      onComplete: (sid: string, _eventMessage: string): void => {
        if (sid === voiceSessionId) {
          void releaseVoiceResources(false, '');
        }
      },
      onError: (sid: string, _errorCode: number, _errorMessage: string): void => {
        if (sid === voiceSessionId) {
          void releaseVoiceResources(true, VOICE_UNAVAILABLE);
        }
      }
    };
    engine.setListener(listener);

    const capturer = await audio.createAudioCapturer({
      streamInfo: {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      capturerInfo: {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0
      }
    });
    voiceCapturer = capturer;
    capturer.on('readData', (buffer: ArrayBuffer): void => {
      if (!voiceActive || voiceEngine === undefined || voiceSessionId !== sessionId) return;
      appendAndFlushPcm(buffer, voiceEngine, sessionId);
    });

    engine.startListening({
      sessionId: sessionId,
      audioInfo: {
        audioType: 'pcm',
        sampleRate: 16000,
        soundChannel: 1,
        sampleBit: 16
      }
    });
    await capturer.start();
  } catch (_) {
    await releaseVoiceResources(true, VOICE_UNAVAILABLE);
  }
}

export async function stopVoiceInput(cancel: boolean = false): Promise<void> {
  await releaseVoiceResources(cancel, '');
}

let activeDelayRequestId: number | undefined;

export function beginBackgroundKeepalive(reason: string = 'Hagent 正在完成当前智能体任务'): void {
  if (activeDelayRequestId !== undefined) return;
  try {
    const info = backgroundTaskManager.requestSuspendDelay(reason, (): void => {
      endBackgroundKeepalive();
    });
    activeDelayRequestId = info.requestId;
  } catch (_) {
    activeDelayRequestId = undefined;
  }
}

export function endBackgroundKeepalive(): void {
  if (activeDelayRequestId === undefined) return;
  const requestId = activeDelayRequestId;
  activeDelayRequestId = undefined;
  try {
    backgroundTaskManager.cancelSuspendDelay(requestId);
  } catch (_) {
    // Task delay may have already expired or been canceled by the system.
  }
}

export async function openTodoReminderInCalendar(
  context: common.UIAbilityContext,
  todoText: string,
  dueTimestamp: number
): Promise<boolean> {
  const titleText = todoText.trim().slice(0, 180);
  if (titleText.length === 0) return false;
  if (!Number.isSafeInteger(dueTimestamp) || !Number.isFinite(new Date(dueTimestamp).getTime())) {
    return false;
  }
  try {
    if (!canIUse('SystemCapability.Applications.CalendarData')) return false;
    const manager = calendarManager.getCalendarManager(context);
    const result = await manager.editEvent({
      type: calendarManager.EventType.NORMAL,
      title: '待办：' + titleText,
      startTime: dueTimestamp,
      endTime: dueTimestamp + 30 * 60 * 1000,
      reminderTime: [0, 10],
      description: '来自 Hagent 本机待办提醒'
    });
    return Number.isSafeInteger(result) && result > 0;
  } catch (_) {
    return false;
  }
}
