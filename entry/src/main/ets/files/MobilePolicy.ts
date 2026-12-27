import { safeParts } from './Safety';

export const MOBILE_TASKS_DIR = 'hagent-mobile-tasks-v1';
export const MOBILE_IMPORTS_DIR = 'attachments';
export const MOBILE_SUFFIXES = '.txt,.md,.markdown,.csv,.tsv,.json,.docx,.xlsx,.pptx,.pdf';

export function taskFolder(id: number): string {
  if (!Number.isSafeInteger(id) || id <= 0) throw new Error('无效的任务编号');
  return 'task-' + id;
}
export function taskUri(id: number): string {
  taskFolder(id);
  return 'mobile:' + id;
}
export function isMobileFile(name: string): boolean {
  return /\.(txt|md|markdown|csv|tsv|json|docx|xlsx|pptx|pdf)$/i.test(name);
}
export function importName(name: string, index: number): string {
  if (safeParts(name).length !== 1 || !isMobileFile(name) || !Number.isSafeInteger(index) || index < 0 || index > 1000) throw new Error('文件名或格式无效');
  const dot = name.lastIndexOf('.');
  const suffix = index ? ' (' + index + ')' : '';
  return name.slice(0, Math.min(dot, 230 - suffix.length)) + suffix + name.slice(dot);
}
export function isImportCopy(path: string): boolean {
  const parts = safeParts(path);
  return parts.length === 2 && parts[0] === MOBILE_IMPORTS_DIR && isMobileFile(parts[1]);
}
export function isSafeChildName(name: string): boolean {
  return typeof name === 'string' && !!name && name !== '.' && name !== '..' && !/[\\/\x00]/.test(name);
}
