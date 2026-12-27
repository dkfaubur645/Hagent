export interface PhoneInput {
  kind: string;
  text: string;
  uri?: string;
}

export interface SharedTextRecord {
  utd: string;
  content?: string;
  uri?: string;
  title?: string;
}

export const PHONE_TEXT_LIMIT = 12000;
const SHARE_ACTION = 'ohos.want.action.sendData';
const SHARE_LIMIT_NOTICE = '\n…（分享内容过长，已截断）';
const MAX_PENDING_INPUTS = 4;
export const MAX_SHARE_RECORDS = 12;

export function isShareAction(action: string | undefined): boolean {
  return action === SHARE_ACTION;
}

export function readShortcut(value: string): PhoneInput | undefined {
  if (value === 'todos' || value === 'ocr' || value === 'new' || value === 'voice') {
    return { kind: value, text: '' };
  }
  return undefined;
}

export function readSharedText(records: SharedTextRecord[], uri: string | undefined): PhoneInput | undefined {
  for (let index = 0; index < Math.min(records.length, MAX_SHARE_RECORDS); index++) {
    const record = records[index];
    if (record.utd !== 'general.text' && record.utd !== 'general.plain-text' && record.utd !== 'general.hyperlink') {
      continue;
    }
    const content = record.content;
    if (typeof content !== 'string' || content.slice(0, PHONE_TEXT_LIMIT).trim().length === 0) continue;
    let text: string;
    if (content.length > PHONE_TEXT_LIMIT) {
      let end = PHONE_TEXT_LIMIT - SHARE_LIMIT_NOTICE.length;
      const codeUnit = content.charCodeAt(end - 1);
      if (codeUnit >= 0xD800 && codeUnit <= 0xDBFF) end--;
      text = content.slice(0, end) + SHARE_LIMIT_NOTICE;
    } else {
      text = content.trim();
    }
    return { kind: 'share', text: text };
  }
  if (uri !== undefined && uri.length <= PHONE_TEXT_LIMIT && /^https?:\/\/[^\s/]+[^\s]*$/i.test(uri)) {
    return { kind: 'share', text: uri };
  }
  return undefined;
}

const MAX_SHARE_URI_LENGTH = 2048;

function isSafeFileUri(value: string | undefined): boolean {
  if (typeof value !== 'string') return false;
  if (value.length === 0 || value.length > MAX_SHARE_URI_LENGTH) return false;
  if (!value.startsWith('file://')) return false;
  return !/[\u0000-\u001F\u007F]/.test(value);
}

function extractFileName(uri: string, title: string | undefined, fallback: string): string {
  if (typeof title === 'string') {
    const cleaned = title.trim();
    if (cleaned.length > 0 && cleaned.length <= 200 && !/[\u0000-\u001F\u007F]/.test(cleaned)) {
      return cleaned;
    }
  }
  const withoutQuery = uri.split('?')[0].split('#')[0];
  const slashIndex = withoutQuery.lastIndexOf('/');
  if (slashIndex >= 0 && slashIndex < withoutQuery.length - 1) {
    const raw = withoutQuery.slice(slashIndex + 1);
    try {
      const decoded = decodeURIComponent(raw).trim();
      if (decoded.length > 0) return decoded;
    } catch (_) {
      if (raw.trim().length > 0) return raw.trim();
    }
  }
  return fallback;
}

function defaultNameForUtd(utd: string): string {
  if (utd === 'com.adobe.pdf') return 'shared.pdf';
  if (utd === 'org.openxmlformats.wordprocessingml.document') return 'shared.docx';
  if (utd === 'org.openxmlformats.spreadsheetml.sheet') return 'shared.xlsx';
  if (utd === 'org.openxmlformats.presentationml.presentation') return 'shared.pptx';
  if (utd === 'general.comma-separated-values-text') return 'shared.csv';
  if (utd === 'general.json') return 'shared.json';
  if (utd === 'general.markdown') return 'shared.md';
  return 'shared.file';
}

function isImageRecord(utd: string, uri: string): boolean {
  return /^general\.(image|jpeg|png|webp|bmp|heic|heif)$/i.test(utd) ||
    /\.(jpg|jpeg|png|webp|bmp|heic)$/i.test(uri.split('?')[0]);
}

function isDocumentUtd(utd: string): boolean {
  return utd === 'com.adobe.pdf' ||
    utd === 'org.openxmlformats.wordprocessingml.document' ||
    utd === 'org.openxmlformats.spreadsheetml.sheet' ||
    utd === 'org.openxmlformats.presentationml.presentation' ||
    utd === 'general.comma-separated-values-text' ||
    utd === 'general.json' ||
    utd === 'general.markdown';
}

function isDocumentExtension(uri: string): boolean {
  return /\.(txt|md|markdown|csv|tsv|json|docx|xlsx|pptx|pdf)$/i.test(uri.split('?')[0]);
}

export function readSharedPayload(records: SharedTextRecord[], uri: string | undefined): PhoneInput | undefined {
  const textHit = readSharedText(records, uri);
  if (textHit !== undefined) return textHit;

  for (let index = 0; index < Math.min(records.length, MAX_SHARE_RECORDS); index++) {
    const record = records[index];
    const rawUri = record.uri;
    if (typeof rawUri !== 'string' || !isSafeFileUri(rawUri)) continue;
    const recordUri: string = rawUri;
    const utd = typeof record.utd === 'string' ? record.utd : '';
    if (isImageRecord(utd, recordUri)) {
      return {
        kind: 'share-image',
        text: extractFileName(recordUri, record.title, 'shared.jpg'),
        uri: recordUri
      };
    }
    const cleanUri = recordUri.split('?')[0].toLowerCase();
    if (cleanUri.endsWith('.hagent.zip')) {
      return {
        kind: 'share-bundle',
        text: extractFileName(recordUri, record.title, 'session.hagent.zip'),
        uri: recordUri
      };
    }
    if (isDocumentUtd(utd) || isDocumentExtension(recordUri)) {
      return {
        kind: 'share-file',
        text: extractFileName(recordUri, record.title, defaultNameForUtd(utd)),
        uri: recordUri
      };
    }
  }
  return undefined;
}

export class PhoneInputQueue {
  private pending: PhoneInput[] = [];
  private listener?: (input: PhoneInput) => void;
  private delivering: boolean = false;

  listen(listener: (input: PhoneInput) => void): void {
    this.listener = listener;
    this.deliver();
  }

  unlisten(): void {
    this.listener = undefined;
  }

  clear(): void {
    this.unlisten();
    this.pending = [];
  }

  push(input: PhoneInput): void {
    if (this.pending.length >= MAX_PENDING_INPUTS) this.pending.shift();
    this.pending.push(input);
    this.deliver();
  }

  private deliver(): void {
    if (this.delivering) return;
    this.delivering = true;
    try {
      while (this.listener !== undefined && this.pending.length > 0) {
        const next = this.pending.shift();
        if (next !== undefined) {
          try {
            this.listener(next);
          } catch (_) {
            // A page callback must not prevent delivery to later subscriptions.
          }
        }
      }
    } finally {
      this.delivering = false;
    }
  }
}
