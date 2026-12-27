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
const state = { selected: [], saved: [], failMoveDest: null };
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
  write: async (fd, buffer, options) => (await handles.get(fd).write(Buffer.from(buffer), 0, buffer.byteLength, options?.offset ?? null)).bytesWritten,
  fsync: fd => handles.get(fd).sync(),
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
const { MOBILE_TASKS_DIR } = await import('../entry/src/main/ets/files/MobilePolicy.ts');

test('a fork copies committed attachments and deletion stays inside its private task', async () => {
  const root = await fsp.mkdtemp(join(tmpdir(), 'hagent-session-'));
  const ctx = { filesDir: root };
  const parent = join(root, MOBILE_TASKS_DIR);
  const task = id => join(parent, 'task-' + id);
  try {
    await Workspace.deleteMobileTask(ctx, 8);
    await assert.rejects(Workspace.deleteMobileTask(ctx, '../outside'));
    const source = new Workspace();
    await source.openMobile(ctx, 1);
    await fsp.writeFile(join(task(1), 'attachments', 'a.txt'), 'original bytes');
    await fsp.writeFile(join(task(1), 'attachments', 'later.txt'), 'later');
    await fsp.writeFile(join(task(1), '.pending', 'draft.txt'), 'draft');
    await fsp.writeFile(join(task(1), 'output.txt'), 'output');
    await fsp.writeFile(join(root, 'outside.txt'), 'outside');

    await assert.rejects(Workspace.forkMobile(ctx, 1, 2, ['attachments/../outside.txt']));
    await assert.rejects(Workspace.forkMobile(ctx, 1, 2, ['output.txt']));
    await assert.rejects(Workspace.forkMobile(ctx, 1, 2, ['attachments/a.txt', 'attachments/draft.txt']));
    await assert.rejects(fsp.access(task(2)), {code: 'ENOENT'});
    state.failMoveDest = '/attachments/a.txt';
    await assert.rejects(Workspace.forkMobile(ctx, 1, 2, ['attachments/a.txt']), /simulated move failure/);
    await assert.rejects(fsp.access(task(2)), {code: 'ENOENT'});

    await Workspace.forkMobile(ctx, 1, 2, ['attachments/a.txt', 'attachments/a.txt']);
    assert.deepEqual(await fsp.readdir(task(2)), ['attachments']);
    assert.deepEqual(await fsp.readdir(join(task(2), 'attachments')), ['a.txt']);
    assert.equal(await fsp.readFile(join(task(2), 'attachments', 'a.txt'), 'utf8'), 'original bytes');
    await assert.rejects(Workspace.forkMobile(ctx, 1, 2, []));

    try {
      await fsp.symlink(root, join(task(2), 'escape'), 'junction');
    } catch (error) {
      if (error.code !== 'EPERM') throw error;
    }
    const escape = join(task(2), 'escape');
    if ((await fsp.lstat(escape).catch(() => undefined))?.isSymbolicLink()) {
      await assert.rejects(Workspace.deleteMobileTask(ctx, 2), /链接/);
      assert.equal(await fsp.readFile(join(task(2), 'attachments', 'a.txt'), 'utf8'), 'original bytes');
      await fsp.unlink(escape);
      await fsp.symlink(root, task(3), 'junction');
      await assert.rejects(Workspace.deleteMobileTask(ctx, 3));
      await fsp.unlink(task(3));
    }
    await Workspace.deleteMobileTask(ctx, 2);
    await Workspace.deleteMobileTask(ctx, 2);
    assert.equal(await fsp.readFile(join(root, 'outside.txt'), 'utf8'), 'outside');
    assert.equal(await fsp.readFile(join(task(1), 'attachments', 'a.txt'), 'utf8'), 'original bytes');
    assert.equal(await fsp.readFile(join(task(1), '.pending', 'draft.txt'), 'utf8'), 'draft');
  } finally {
    await fsp.rm(root, {recursive: true, force: true});
  }
});

