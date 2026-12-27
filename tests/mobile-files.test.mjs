import assert from 'node:assert/strict';
import { test } from 'node:test';
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import * as fsp from 'node:fs/promises';
import { readFileSync, constants } from 'node:fs';
import { pathToFileURL, fileURLToPath } from 'node:url';
import { join, basename } from 'node:path';
import { randomUUID } from 'node:crypto';
import { tmpdir } from 'node:os';

const handles = new Map();
const state = { selected: [], saved: [], failMoveDest: null, failSync: false, writeLimit: Infinity, saveName: '' };
const OpenMode = { READ_ONLY: 0, WRITE_ONLY: 1, CREATE: 64, NONBLOCK: 2048, NOFOLLOW: 131072 };
function nativePath(path) { return path.startsWith('file://') ? fileURLToPath(path) : path; }
async function translated(fn) {
  try { return await fn(); } catch (e) {
    const code = { ENOENT: 13900002, EEXIST: 13900015, EACCES: 13900012 }[e.code];
    if (code) e.code = code;
    throw e;
  }
}
function statShape(stat) {
  return { ino: stat.ino, size: Number(stat.size), mtime: Number(stat.mtimeMs), ctime: Number(stat.ctimeMs), mtimeNs: stat.mtimeNs, ctimeNs: stat.ctimeNs, isFile: () => stat.isFile(), isDirectory: () => stat.isDirectory(), isSymbolicLink: () => stat.isSymbolicLink() };
}
const fs = {
  OpenMode,
  mkdir: path => translated(() => fsp.mkdir(path)),
  rmdir: path => translated(() => fsp.rmdir(path)),
  unlink: path => translated(() => fsp.unlink(path)),
  lstat: async path => statShape(await translated(() => fsp.lstat(nativePath(path), { bigint: true }))),
  stat: async fd => statShape(await handles.get(fd).stat({ bigint: true })),
  access: async path => { try { await translated(() => fsp.access(path)); return true; } catch (e) { if (e.code === 13900002) return false; throw e; } },
  listFile: async (path, options) => { const values = await fsp.readdir(path); return options?.listNum ? values.slice(0, options.listNum) : values; },
  open: async (path, mode = 0) => {
    const flags = (mode & 1 ? constants.O_WRONLY : constants.O_RDONLY) | (mode & OpenMode.CREATE ? constants.O_CREAT : 0);
    const file = await translated(() => fsp.open(nativePath(path), flags));
    handles.set(file.fd, file);
    return { fd: file.fd };
  },
  close: async file => { const handle = handles.get(file.fd); handles.delete(file.fd); await handle.close(); },
  read: async (fd, buffer, options) => (await handles.get(fd).read(Buffer.from(buffer), 0, buffer.byteLength, options?.offset ?? null)).bytesRead,
  write: async (fd, buffer, options) => (await handles.get(fd).write(Buffer.from(buffer), 0,
    Math.min(buffer.byteLength, state.writeLimit), options?.offset ?? null)).bytesWritten,
  fsync: fd => {
    if (state.failSync) throw new Error('simulated sync failure');
    return handles.get(fd).sync();
  },
  truncate: (fd, size) => handles.get(fd).truncate(size),
  rename: (src, dest) => translated(() => fsp.rename(src, dest)),
  moveFile: async (src, dest, mode) => {
    assert.equal(mode, 1, 'new files must use no-overwrite move');
    if (state.failMoveDest && dest.endsWith(state.failMoveDest)) { state.failMoveDest = null; throw new Error('simulated move failure'); }
    await translated(() => fsp.link(src, dest));
    await fsp.unlink(src);
  }
};
class MockUri {
  constructor(uri) { this.path = nativePath(uri); this.name = basename(this.path); }
  isRemoteUri() { return false; }
}
class Picker {
  async select(options) {
    assert.equal(options.selectMode, undefined, 'mobile Picker must keep default FILE mode');
    assert.equal(options.maxSelectNumber, 10);
    return state.selected;
  }
  async save(options) {
    assert.equal(options.newFileNames.length, 1);
    state.saveName = options.newFileNames[0];
    return state.saved;
  }
}
const picker = { DocumentViewPicker: Picker, DocumentSelectOptions: class {}, DocumentSaveOptions: class {} };
const util = { generateRandomUUID: () => randomUUID(), TextDecoder: { create: (...args) => ({ decodeToString: bytes => new TextDecoder(...args).decode(bytes) }) } };
const fileShare = {};
globalThis.__mobileMocks = { fs, picker, util, fileShare, MockUri };
const mockUrl = 'data:text/javascript,' + encodeURIComponent(`const mocks = globalThis.__mobileMocks;
export const fileIo = mocks.fs, picker = mocks.picker, util = mocks.util, fileShare = mocks.fileShare, fileUri = { FileUri: mocks.MockUri }, common = {}, BusinessError = Error;`);
registerHooks({
  resolve(specifier, context, next) {
    if (specifier.startsWith('@kit.')) return { url: mockUrl, shortCircuit: true };
    if (specifier.startsWith('.') && !/\.(ts|ets|mjs)$/.test(specifier)) return next(specifier + '.ts', context);
    return next(specifier, context);
  },
  load(url, context, next) {
    if (url.endsWith('/Workspace.ets')) {
      const source = readFileSync(fileURLToPath(url), 'utf8')
        .replace('{ Tool, CancelToken }', '{ CancelToken }').replace('makeXlsx, Cell,', 'makeXlsx,');
      return { format: 'module', source: stripTypeScriptTypes(source), shortCircuit: true };
    }
    return next(url, context);
  }
});
const { Workspace } = await import('../entry/src/main/ets/files/Workspace.ets');
const { CancelToken } = await import('../entry/src/main/ets/core/Agent.ts');
const { taskFolder, taskUri, importName, isImportCopy, isMobileFile, MOBILE_TASKS_DIR } = await import('../entry/src/main/ets/files/MobilePolicy.ts');

test('mobile path policy', () => {
  assert.equal(taskUri(42), 'mobile:42');
  for (const value of [-1, 0, 1.5, NaN, Number.MAX_SAFE_INTEGER + 1]) assert.throws(() => taskFolder(value));
  assert.equal(importName('报告.md', 2), '报告 (2).md');
  for (const name of ['../secret.md', 'a/b.txt', '.env.txt', 'app.exe', 'key.pem']) assert.throws(() => importName(name, 0));
  assert.equal(isMobileFile('REPORT.XLSX'), true);
  assert.equal(isImportCopy('attachments/报告.md'), true);
  assert.equal(isImportCopy('报告.md'), false);
  assert.throws(() => isImportCopy('attachments/../报告.md'));
});

test('pure chat exports valid Markdown without opening a mobile workspace', async () => {
  const root = await fsp.mkdtemp(join(tmpdir(), 'hagent-chat-export-'));
  const workspace = new Workspace();
  const context = {};
  const output = join(root, '会话 📄.md');
  try {
    state.saved = [];
    assert.equal(await workspace.exportConversation(context, '取消导出'), false);
    assert.equal(state.saveName, 'conversation.md');

    state.saved = ['https://example.test/conversation.md'];
    await assert.rejects(workspace.exportConversation(context, '无效位置'), /保存位置无效/);
    await fsp.writeFile(output, '保留原文');
    state.saved = [pathToFileURL(output).href];
    await assert.rejects(workspace.exportConversation(context, '拒绝覆盖'), /空白文件/);
    assert.equal(await fsp.readFile(output, 'utf8'), '保留原文');

    await fsp.writeFile(output, '');
    const markdown = '# 对话\n\n' + 'a'.repeat(65524) + '📎 跨字节边界\n' + '中文内容 😀\n'.repeat(5000);
    state.writeLimit = 20000;
    state.failSync = true;
    await assert.rejects(workspace.exportConversation(context, markdown), /simulated sync failure/);
    assert.equal((await fsp.stat(output)).size, 0);
    assert.equal(handles.size, 0);

    state.failSync = false;
    assert.equal(await workspace.exportConversation(context, markdown), true);
    assert.deepEqual(await fsp.readFile(output), Buffer.from(markdown, 'utf8'));
    assert.equal(workspace.uri, '');
    assert.equal(handles.size, 0);
  } finally {
    state.saved = [];
    state.failSync = false;
    state.writeLimit = Infinity;
    await fsp.rm(root, { recursive: true, force: true });
  }
});

test('Workspace uses Picker copies, safe output, and isolated task roots with real filesystem operations', async () => {
  const root = await fsp.mkdtemp(join(tmpdir(), 'hagent-mobile-'));
  const app = join(root, 'app');
  const sourceA = join(root, 'outside-a');
  const sourceB = join(root, 'outside-b');
  await Promise.all([app, sourceA, sourceB].map(path => fsp.mkdir(path)));
  const fileA = join(sourceA, '原始.md');
  const fileB = join(sourceB, '原始.md');
  const rejected = join(sourceB, 'bad.exe');
  const large = join(sourceB, 'large.txt');
  await fsp.writeFile(fileA, '原文甲');
  await fsp.writeFile(fileB, '原文乙');
  await fsp.writeFile(rejected, 'bad');
  await fsp.writeFile(large, Buffer.alloc(2 * 1024 * 1024 + 1));
  const ctx = { filesDir: app };
  const w = new Workspace();
  const taskTwo = new Workspace();
  const invoke = (workspace, name, args) => workspace.tools().find(tool => tool.name === name).run(JSON.stringify(args), new CancelToken());
  try {
    await w.openMobile(ctx, 1);
    assert.equal(w.uri, 'mobile:1');
    assert.equal(w.persistent, false);
    state.selected = [];
    assert.deepEqual(await w.importMobile(ctx), []);
    state.selected = [pathToFileURL(fileA).href, pathToFileURL(fileB).href];
    const imported = await w.importMobile(ctx);
    assert.deepEqual(imported, ['attachments/原始.md', 'attachments/原始 (1).md']);
    await assert.rejects(invoke(w, 'read_file', { path: imported[0] }));
    assert.doesNotMatch(await invoke(w, 'list_dir', { path: '.' }), /pending/);
    state.failMoveDest = '/attachments/原始 (1).md';
    await assert.rejects(w.commitMobileCopies(imported), /simulated move failure/);
    for (const path of imported) await assert.rejects(invoke(w, 'read_file', { path }));
    assert.equal((await fsp.readdir(join(app, MOBILE_TASKS_DIR, 'task-1', '.pending'))).length, 2);
    await w.commitMobileCopies(imported);
    assert.match(await invoke(w, 'read_file', { path: imported[0] }), /原文甲/);
    assert.match(await invoke(w, 'read_file', { path: imported[1] }), /原文乙/);
    assert.equal(await fsp.readFile(fileA, 'utf8'), '原文甲');
    assert.equal(await fsp.readFile(fileB, 'utf8'), '原文乙');
    await assert.rejects(invoke(w, 'edit_file', { path: imported[0], oldText: '甲', newText: '丙' }), /独立文件/);
    await assert.rejects(invoke(w, 'make_dir', { path: 'attachments/evil' }));
    await assert.rejects(invoke(w, 'write_file', { path: 'run.exe', content: 'bad' }));
    await assert.rejects(invoke(w, 'write_file', { path: 'fake.docx', content: 'bad' }));
    await invoke(w, 'write_file', { path: '修订.md', content: '修订丙' });
    state.saved = [];
    assert.equal(await w.exportMobile(ctx, '修订.md'), false);
    state.saved = [pathToFileURL(fileA).href];
    await assert.rejects(w.exportMobile(ctx, '修订.md'), /新的空白文件/);
    assert.equal(await fsp.readFile(fileA, 'utf8'), '原文甲');
    const output = join(sourceA, '修订.md');
    await fsp.writeFile(output, ''); // Save Picker creates the selected destination.
    state.saved = [pathToFileURL(output).href];
    assert.equal(await w.exportMobile(ctx, '修订.md'), true);
    assert.equal(await fsp.readFile(output, 'utf8'), '修订丙');
    await taskTwo.openMobile(ctx, 2);
    assert.equal(taskTwo.uri, 'mobile:2');
    await assert.rejects(invoke(taskTwo, 'read_file', { path: imported[0] }));
    await assert.rejects(invoke(taskTwo, 'read_file', { path: '../task-1/修订.md' }));
    await w.openMobile(ctx, 1);
    assert.match(await invoke(w, 'read_file', { path: '修订.md' }), /修订丙/);
    state.selected = [pathToFileURL(fileA).href, pathToFileURL(rejected).href];
    await assert.rejects(w.importMobile(ctx));
    state.selected = [pathToFileURL(large).href];
    await assert.rejects(w.importMobile(ctx), /2 MB/);
    const files = await fsp.readdir(join(app, MOBILE_TASKS_DIR, 'task-1', 'attachments'));
    assert.deepEqual(await fsp.readdir(join(app, MOBILE_TASKS_DIR, 'task-1', '.pending')), []);
    assert.deepEqual(files.sort(), imported.map(path => basename(path)).sort());
    await assert.rejects(w.removeMobileCopy('修订.md'));
    await w.removeMobileCopy(imported[0]);
    assert.match(await invoke(w, 'read_file', { path: imported[0] }), /原文甲/);
    state.selected = [pathToFileURL(fileA).href];
    const pending = await w.importMobile(ctx);
    assert.deepEqual(pending, ['attachments/原始 (2).md']);
    await assert.rejects(w.commitMobileCopies(pending, async () => {
      assert.match(await invoke(w, 'read_file', { path: pending[0] }), /原文甲/);
      throw new Error('database publish failed');
    }), /database publish failed/);
    await assert.rejects(invoke(w, 'read_file', { path: pending[0] }));
    assert.match(await invoke(w, 'read_file', { path: imported[0] }), /原文甲/);
    assert.match(await invoke(w, 'read_file', { path: imported[1] }), /原文乙/);
    assert.equal((await fsp.readdir(join(app, MOBILE_TASKS_DIR, 'task-1', '.pending'))).length, 1);
    let published = false;
    await w.commitMobileCopies(pending, async () => { published = true; });
    assert.equal(published, true);
    assert.match(await invoke(w, 'read_file', { path: pending[0] }), /原文甲/);
    const toRemove = await w.importMobile(ctx);
    await w.removeMobileCopy(toRemove[0]);
    const stale = await w.importMobile(ctx);
    const reopened = new Workspace();
    await reopened.openMobile(ctx, 1);
    await assert.rejects(reopened.commitMobileCopies(stale));
    assert.match(await invoke(reopened, 'read_file', { path: imported[0] }), /原文甲/);
    assert.equal(await fsp.readFile(fileA, 'utf8'), '原文甲');
    await Workspace.clearMobile(ctx);
    assert.deepEqual(await fsp.readdir(join(app, MOBILE_TASKS_DIR)), []);
    assert.equal(await fsp.readFile(fileA, 'utf8'), '原文甲');
    assert.equal(await fsp.readFile(output, 'utf8'), '修订丙');
    assert.equal(handles.size, 0);
  } finally { await fsp.rm(root, { recursive: true, force: true }); }
});


