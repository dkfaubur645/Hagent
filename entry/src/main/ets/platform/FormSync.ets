import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { formBindingData, formProvider } from '@kit.FormKit';

const FORM_STORE_NAME = 'hagent_form_store';
const KEY_FORM_IDS = 'formIds';
const KEY_REMAINING = 'remaining';
const KEY_PREVIEW_LINES = 'previewLines';

function getStore(context: common.Context): preferences.Preferences | undefined {
  try {
    return preferences.getPreferencesSync(context, { name: FORM_STORE_NAME });
  } catch (_) {
    return undefined;
  }
}

function readStringArray(store: preferences.Preferences, key: string): string[] {
  const raw = store.getSync(key, '[]');
  if (typeof raw !== 'string') return [];
  try {
    const parsed: Object = JSON.parse(raw) as Object;
    if (!Array.isArray(parsed)) return [];
    const result: string[] = [];
    for (let i = 0; i < parsed.length; i++) {
      const item: Object = parsed[i] as Object;
      if (typeof item === 'string') result.push(item);
    }
    return result;
  } catch (_) {
    return [];
  }
}

export function recordFormId(context: common.Context, formId: string): void {
  const store = getStore(context);
  if (store === undefined || formId.length === 0) return;
  const ids = readStringArray(store, KEY_FORM_IDS);
  if (!ids.includes(formId)) {
    ids.push(formId);
    try {
      store.putSync(KEY_FORM_IDS, JSON.stringify(ids));
      store.flush();
    } catch (_) { }
  }
}

export function removeFormId(context: common.Context, formId: string): void {
  const store = getStore(context);
  if (store === undefined || formId.length === 0) return;
  const ids = readStringArray(store, KEY_FORM_IDS).filter((id: string): boolean => id !== formId);
  try {
    store.putSync(KEY_FORM_IDS, JSON.stringify(ids));
    store.flush();
  } catch (_) { }
}

export function buildFormPayload(context: common.Context): Record<string, Object> {
  const store = getStore(context);
  let remaining = 0;
  let previewLines: string[] = [];
  if (store !== undefined) {
    const rawCount = store.getSync(KEY_REMAINING, 0);
    if (typeof rawCount === 'number' && Number.isFinite(rawCount) && rawCount >= 0) {
      remaining = Math.floor(rawCount);
    }
    previewLines = readStringArray(store, KEY_PREVIEW_LINES);
  }
  const line1 = previewLines.length > 0 ? previewLines[0] : '';
  const line2 = previewLines.length > 1 ? previewLines[1] : '';
  const line3 = previewLines.length > 2 ? previewLines[2] : '';
  const payload: Record<string, Object> = {
    'remaining': remaining,
    'line1': line1,
    'line2': line2,
    'line3': line3
  };
  return payload;
}

export async function syncTodoWidgets(
  context: common.Context,
  remaining: number,
  undoneTexts: string[]
): Promise<void> {
  const store = getStore(context);
  const safeRemaining = Math.max(0, Math.floor(remaining));
  const topLines = undoneTexts
    .map((item: string): string => item.trim())
    .filter((item: string): boolean => item.length > 0)
    .slice(0, 3);
  if (store !== undefined) {
    try {
      store.putSync(KEY_REMAINING, safeRemaining);
      store.putSync(KEY_PREVIEW_LINES, JSON.stringify(topLines));
      store.flush();
    } catch (_) { }
  }
  const payload = buildFormPayload(context);
  const binding = formBindingData.createFormBindingData(payload);
  const formIds = store !== undefined ? readStringArray(store, KEY_FORM_IDS) : [];
  for (let i = 0; i < formIds.length; i++) {
    try {
      await formProvider.updateForm(formIds[i], binding);
    } catch (_) {
      // Ignore stale form IDs safely.
    }
  }
}
