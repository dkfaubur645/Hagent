import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileShare, fileUri, picker } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { Tool, CancelToken } from '../core/Agent';
import { safeParts, encodeUtf8, replaceOnce } from './Safety';
import { makeDocx, makeXlsx, Cell, readStoredOffice, extractOfficeText, extractXlsxWorkbookText, extractPptxText, extractPdfText } from './Office';
import type { BundleFile } from './Office';
import { MOBILE_TASKS_DIR, MOBILE_IMPORTS_DIR, MOBILE_SUFFIXES, taskFolder, taskUri, isMobileFile, importName, isImportCopy, isSafeChildName } from './MobilePolicy';

interface Args {
  path?: string;
  query?: string;
  offset?: number;
  limit?: number;
  content?: string;
  oldText?: string;
  newText?: string;
  title?: string;
  paragraphs?: string[];
  sheetName?: string;
  rows?: Cell[][];
}
interface Located { path: string; stat?: fs.Stat; }
const MAX_BYTES = 2 * 1024 * 1024;
const MOBILE_PENDING_DIR = '.pending';
const ROOT_SCHEMA = '{"type":"object","properties":{"path":{"type":"string"}},"required":["path"],"additionalProperties":false}';
function same(a: fs.Stat, b: fs.Stat): boolean {
  return a.ino === b.ino && a.size === b.size && a.mtime === b.mtime && a.ctime === b.ctime && a.mtimeNs === b.mtimeNs && a.ctimeNs === b.ctimeNs;
}
function parse(raw: string): Args {
  const args = JSON.parse(raw) as Args;
  if (!args || typeof args !== 'object' || Array.isArray(args)) throw new Error('参数必须是 JSON 对象');
  return args;
}
function required(value: string | undefined): string {
  if (typeof value !== 'string') throw new Error('缺少字符串参数');
  return value;
}
export class Workspace {
  uri: string = '';
  persistent: boolean = false;
  private root: string = '';
  private rootInode: bigint = BigInt(0);
  private busy: boolean = false;
  private mobile: boolean = false;

  private static async directory(path: string): Promise<fs.Stat> {
    try { await fs.mkdir(path); } catch (e) {
      if ((e as BusinessError).code !== 13900015) throw e as Error;
    }
    const stat = await fs.lstat(path);
    if (!stat.isDirectory() || stat.isSymbolicLink()) throw new Error('手机任务目录无效');
    return stat;
  }
  private static async fileBytes(file: fs.File): Promise<Uint8Array> {
    const stat = await fs.stat(file.fd);
    if (!stat.isFile() || stat.size < 0 || stat.size > MAX_BYTES) throw new Error('仅支持不超过 2 MB 的普通文件');
    const bytes = new Uint8Array(stat.size);
    let offset = 0;
    while (offset < bytes.length) {
      const buffer = new ArrayBuffer(Math.min(65536, bytes.length - offset));
      const count = await fs.read(file.fd, buffer, { offset: offset });
      if (count <= 0) throw new Error('文件读取不完整');
      bytes.set(new Uint8Array(buffer, 0, count), offset);
      offset += count;
    }
    if (!same(stat, await fs.stat(file.fd))) throw new Error('文件在读取时发生变化');
    return bytes;
  }

  async openMobile(context: common.UIAbilityContext, taskId: number): Promise<void> {
    const name = taskFolder(taskId);
    if (this.busy) throw new Error('工作区忙');
    this.busy = true;
    try {
      const parent = context.filesDir + '/' + MOBILE_TASKS_DIR;
      await Workspace.directory(parent);
      const root = parent + '/' + name;
      const stat = await Workspace.directory(root);
      await Workspace.directory(root + '/' + MOBILE_IMPORTS_DIR);
      const pending = root + '/' + MOBILE_PENDING_DIR;
      await Workspace.directory(pending);
      if (!this.mobile || this.root !== root || this.rootInode !== stat.ino) {
        await Workspace.removeTree(pending, 0);
        await Workspace.directory(pending);
      }
      this.root = root;
      this.rootInode = stat.ino;
      this.uri = taskUri(taskId);
      this.mobile = true;
      this.persistent = false;
    } finally { this.busy = false; }
  }

  private async locatePending(relative: string, allowMissing: boolean, signal: CancelToken): Promise<Located> {
    if (!this.mobile || !isImportCopy(relative)) throw new Error('未发送附件路径无效');
    const root = await this.locate('.', false, signal);
    const parent = root.path + '/' + MOBILE_PENDING_DIR;
    const directory = await fs.lstat(parent);
    if (!directory.isDirectory() || directory.isSymbolicLink()) throw new Error('未发送附件目录无效');
    const path = parent + '/' + safeParts(relative)[1];
    let stat: fs.Stat;
    try { stat = await fs.lstat(path); } catch (e) {
      if (allowMissing && (e as BusinessError).code === 13900002) return { path: path };
      throw e as Error;
    }
    if (!stat.isFile() || stat.isSymbolicLink()) throw new Error('未发送附件类型无效');
    signal.check();
    return { path: path, stat: stat };
  }

  async importMobile(context: common.UIAbilityContext): Promise<string[]> {
    if (!this.mobile || this.busy) throw new Error('任务工作区尚未就绪或正在写入');
    this.busy = true;
    const created: string[] = [];
    const signal = new CancelToken();
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 10;
      options.fileSuffixFilters = ['支持的办公文档|' + MOBILE_SUFFIXES];
      const selected = await new picker.DocumentViewPicker(context).select(options);
      if (!selected.length) return [];
      if (selected.length > 10) throw new Error('每次最多选择 10 个文件');
      for (const uri of selected) {
        if (!uri.startsWith('file://')) throw new Error('文件 URI 无效');
        const parsed = new fileUri.FileUri(uri);
        const name = parsed.name;
        let candidate = '';
        for (let i = 0; i <= 1000; i++) {
          const relative = MOBILE_IMPORTS_DIR + '/' + importName(name, i);
          const loc = await this.locate(relative, true, signal);
          const pending = await this.locatePending(relative, true, signal);
          if (!loc.stat && !pending.stat) { candidate = relative; break; }
        }
        if (!candidate) throw new Error('无法分配附件文件名');
        const input = await fs.open(uri, fs.OpenMode.READ_ONLY | fs.OpenMode.NONBLOCK | fs.OpenMode.NOFOLLOW);
        let data: Uint8Array;
        try { data = await Workspace.fileBytes(input); } finally { await fs.close(input); }
        await this.save(candidate, data, signal, undefined, true);
        created.push(candidate);
      }
      return created;
    } catch (e) {
      for (const path of created) {
        try { const loc = await this.locatePending(path, false, signal); if (loc.stat?.isFile()) await fs.unlink(loc.path); } catch (_) {}
      }
      throw e as Error;
    } finally { this.busy = false; }
  }

  async removeMobileCopy(path: string): Promise<void> {
    if (!this.mobile || !isImportCopy(path)) throw new Error('只能移除本任务的导入附件');
    await this.writeGuard(async () => {
      const loc = await this.locatePending(path, true, new CancelToken());
      if (loc.stat) {
        if (!loc.stat.isFile()) throw new Error('附件类型无效');
        await fs.unlink(loc.path);
      }
      return '';
    }, new CancelToken());
  }

  async commitMobileCopies(paths: string[], publish?: () => Promise<void>): Promise<void> {
    if (!this.mobile || !Array.isArray(paths) || paths.length > 100) throw new Error('未发送附件列表无效');
    const signal = new CancelToken();
    await this.writeGuard(async () => {
      const seen = new Set<string>();
      const moved: string[] = [];
      for (const path of paths) {
        if (seen.has(path)) throw new Error('重复的附件路径');
        seen.add(path);
        const source = await this.locatePending(path, false, signal);
        const destination = await this.locate(path, true, signal);
        if (!source.stat?.isFile() || destination.stat) throw new Error('附件已提交或目标已存在');
      }
      try {
        for (const path of paths) {
          const source = await this.locatePending(path, false, signal);
          const destination = await this.locate(path, true, signal);
          if (destination.stat) throw new Error('附件目标已存在');
          await fs.moveFile(source.path, destination.path, 1);
          moved.push(path);
        }
        if (publish) await publish();
      } catch (e) {
        let rollbackFailed = false;
        for (const path of moved.reverse()) {
          try {
            const source = await this.locate(path, false, signal);
            const pending = await this.locatePending(path, true, signal);
            if (pending.stat || !source.stat?.isFile()) throw new Error('附件回滚冲突');
            await fs.moveFile(source.path, pending.path, 1);
          } catch (_) { rollbackFailed = true; }
        }
        if (rollbackFailed) throw new Error('附件提交失败且回滚不完整，请重新打开任务');
        throw e as Error;
      }
      return '';
    }, signal);
  }

  async exportMobile(context: common.UIAbilityContext, path: string): Promise<boolean> {
    if (!this.mobile || this.busy || !isMobileFile(path)) throw new Error('仅支持导出任务中的办公文档');
    this.busy = true;
    try {
      const loc = await this.locate(path, false, new CancelToken());
      if (!loc.stat?.isFile()) throw new Error('请选择文件');
      const input = await fs.open(loc.path, fs.OpenMode.READ_ONLY | fs.OpenMode.NOFOLLOW | fs.OpenMode.NONBLOCK);
      let bytes: Uint8Array;
      try {
        if (!same(loc.stat, await fs.stat(input.fd))) throw new Error('文件发生变化');
        bytes = await Workspace.fileBytes(input);
      } finally { await fs.close(input); }
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [path.slice(path.lastIndexOf('/') + 1)];
      const selected = await new picker.DocumentViewPicker(context).save(options);
      if (!selected.length) return false;
      if (selected.length !== 1 || !selected[0].startsWith('file://')) throw new Error('保存位置无效');
      const output = await fs.open(selected[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.NONBLOCK | fs.OpenMode.NOFOLLOW);
      try {
        const stat = await fs.stat(output.fd);
        if (!stat.isFile() || stat.size !== 0 || stat.ino === loc.stat.ino) throw new Error('请选择新的空白文件，原文件不会被覆盖');
        let offset = 0;
        try {
          while (offset < bytes.length) {
            const chunk = bytes.slice(offset, offset + 65536);
            const count = await fs.write(output.fd, chunk.buffer as ArrayBuffer, { offset: offset });
            if (count <= 0) throw new Error('导出写入失败');
            offset += count;
          }
          await fs.fsync(output.fd);
        } catch (e) {
          try { await fs.truncate(output.fd, 0); } catch (_) {}
          throw e as Error;
        }
      } finally { await fs.close(output); }
      return true;
    } finally { this.busy = false; }
  }
  async exportConversation(context: common.UIAbilityContext, content: string): Promise<boolean> {
    if (this.busy) throw new Error('另一个文件操作正在执行');
    this.busy = true;
    try {
      const bytes = encodeUtf8(content);
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = ['conversation.md'];
      const selected = await new picker.DocumentViewPicker(context).save(options);
      if (!selected.length) return false;
      if (selected.length !== 1 || !selected[0].startsWith('file://')) throw new Error('保存位置无效');
      const output = await fs.open(selected[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.NONBLOCK | fs.OpenMode.NOFOLLOW);
      try {
        const stat = await fs.stat(output.fd);
        if (!stat.isFile() || stat.size !== 0) throw new Error('请选择新的空白文件，原文件不会被覆盖');
        let offset = 0;
        try {
          while (offset < bytes.length) {
            const chunk = bytes.slice(offset, offset + 65536);
            const count = await fs.write(output.fd, chunk.buffer as ArrayBuffer, { offset: offset });
            if (count <= 0) throw new Error('导出写入失败');
            offset += count;
          }
          await fs.fsync(output.fd);
        } catch (e) {
          try { await fs.truncate(output.fd, 0); } catch (_) {}
          throw e as Error;
        }
      } finally { await fs.close(output); }
      return true;
    } finally { this.busy = false; }
  }
  async stageExternalFileUri(uri: string, fallbackName: string = 'shared.txt'): Promise<string> {
    if (!this.mobile || this.busy) throw new Error('任务工作区尚未就绪或正在写入');
    if (!uri.startsWith('file://')) throw new Error('文件 URI 无效');
    this.busy = true;
    const signal = new CancelToken();
    try {
      const parsed = new fileUri.FileUri(uri);
      const rawName = parsed.name || fallbackName;
      const name = isMobileFile(rawName) ? rawName : fallbackName;
      let candidate = '';
      for (let i = 0; i <= 1000; i++) {
        const relative = MOBILE_IMPORTS_DIR + '/' + importName(name, i);
        const loc = await this.locate(relative, true, signal);
        const pending = await this.locatePending(relative, true, signal);
        if (!loc.stat && !pending.stat) { candidate = relative; break; }
      }
      if (!candidate) throw new Error('无法分配附件文件名');
      const input = await fs.open(uri, fs.OpenMode.READ_ONLY | fs.OpenMode.NONBLOCK | fs.OpenMode.NOFOLLOW);
      let data: Uint8Array;
      try { data = await Workspace.fileBytes(input); } finally { await fs.close(input); }
      await this.save(candidate, data, signal, undefined, true);
      return candidate;
    } finally { this.busy = false; }
  }
  async exportSessionBundle(context: common.UIAbilityContext, fileName: string, bundleBytes: Uint8Array): Promise<boolean> {
    if (this.busy) throw new Error('另一个文件操作正在执行');
    this.busy = true;
    try {
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [fileName.endsWith('.hagent.zip') ? fileName : fileName + '.hagent.zip'];
      const selected = await new picker.DocumentViewPicker(context).save(options);
      if (!selected.length) return false;
      if (selected.length !== 1 || !selected[0].startsWith('file://')) throw new Error('保存位置无效');
      const output = await fs.open(selected[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.NONBLOCK | fs.OpenMode.NOFOLLOW);
      try {
        const stat = await fs.stat(output.fd);
        if (!stat.isFile() || stat.size !== 0) throw new Error('请选择新的空白文件，原文件不会被覆盖');
        let offset = 0;
        try {
          while (offset < bundleBytes.length) {
            const chunk = bundleBytes.slice(offset, offset + 65536);
            const count = await fs.write(output.fd, chunk.buffer as ArrayBuffer, { offset: offset });
            if (count <= 0) throw new Error('导出写入失败');
            offset += count;
          }
          await fs.fsync(output.fd);
        } catch (e) {
          try { await fs.truncate(output.fd, 0); } catch (_) {}
          throw e as Error;
        }
      } finally { await fs.close(output); }
      return true;
    } finally { this.busy = false; }
  }
  async importSessionBundle(context: common.UIAbilityContext): Promise<Uint8Array | undefined> {
    if (this.busy) throw new Error('另一个文件操作正在执行');
    this.busy = true;
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['Hagent 会话包|.zip'];
      const selected = await new picker.DocumentViewPicker(context).select(options);
      if (!selected.length) return undefined;
      const uri = selected[0];
      if (!uri.startsWith('file://')) throw new Error('文件 URI 无效');
      const input = await fs.open(uri, fs.OpenMode.READ_ONLY | fs.OpenMode.NONBLOCK | fs.OpenMode.NOFOLLOW);
      try {
        const stat = await fs.stat(input.fd);
        if (!stat.isFile() || stat.size < 0 || stat.size > 4 * 1024 * 1024) throw new Error('会话包超过 4 MB');
        const bytes = new Uint8Array(stat.size);
        let offset = 0;
        while (offset < bytes.length) {
          const buffer = new ArrayBuffer(Math.min(65536, bytes.length - offset));
          const count = await fs.read(input.fd, buffer, { offset: offset });
          if (count <= 0) throw new Error('文件读取不完整');
          bytes.set(new Uint8Array(buffer, 0, count), offset);
          offset += count;
        }
        return bytes;
      } finally { await fs.close(input); }
    } finally { this.busy = false; }
  }
  async collectTaskFiles(): Promise<BundleFile[]> {
    if (!this.mobile) return [];
    const signal = new CancelToken();
    const results: BundleFile[] = [];
    const root = await this.locate('.', false, signal);
    const attDir = root.path + '/' + MOBILE_IMPORTS_DIR;
    const names = await fs.listFile(attDir);
    for (const name of names) {
      if (results.length >= 12) break;
      if (!isSafeChildName(name) || !isMobileFile(name)) continue;
      const rel = MOBILE_IMPORTS_DIR + '/' + name;
      const loc = await this.locate(rel, false, signal);
      if (!loc.stat?.isFile() || loc.stat.size > MAX_BYTES) continue;
      const input = await fs.open(loc.path, fs.OpenMode.READ_ONLY | fs.OpenMode.NONBLOCK | fs.OpenMode.NOFOLLOW);
      try {
        const data = await Workspace.fileBytes(input);
        results.push({ path: rel, data: data });
      } finally { await fs.close(input); }
    }
    return results;
  }
  async restoreTaskFiles(files: BundleFile[]): Promise<void> {
    if (!this.mobile) throw new Error('任务工作区尚未就绪');
    const signal = new CancelToken();
    await this.writeGuard(async () => {
      for (const file of files) {
        if (!isImportCopy(file.path)) continue;
        const loc = await this.locate(file.path, true, signal);
        if (!loc.stat) await this.save(file.path, file.data, signal, undefined, false);
      }
      return '';
    }, signal);
  }

  private static async removeTree(path: string, depth: number): Promise<void> {
    if (depth > 64) throw new Error('任务目录层级过深');
    const stat = await fs.lstat(path);
    if (stat.isSymbolicLink() || !stat.isDirectory()) { await fs.unlink(path); return; }
    const names = await fs.listFile(path);
    for (const name of names) {
      if (!isSafeChildName(name)) throw new Error('任务目录中存在无效文件名');
      await Workspace.removeTree(path + '/' + name, depth + 1);
    }
    await fs.rmdir(path);
  }

  private static async mobileDirectory(path: string): Promise<fs.Stat | undefined> {
    let stat: fs.Stat;
    try { stat = await fs.lstat(path); } catch (error) {
      if ((error as BusinessError).code === 13900002) return undefined;
      throw error as Error;
    }
    if (!stat.isDirectory() || stat.isSymbolicLink()) throw new Error('手机任务目录无效');
    return stat;
  }

  private static async inspectMobileTree(path: string, depth: number, items: Located[]): Promise<void> {
    if (depth > 64) throw new Error('任务目录层级过深');
    const stat = await fs.lstat(path);
    if (stat.isSymbolicLink() || (!stat.isDirectory() && !stat.isFile())) throw new Error('任务包含链接或特殊文件');
    items.push({ path: path, stat: stat });
    if (!stat.isDirectory()) return;
    for (const name of await fs.listFile(path)) {
      if (!isSafeChildName(name)) throw new Error('任务目录中存在无效文件名');
      await Workspace.inspectMobileTree(path + '/' + name, depth + 1, items);
    }
  }

  static async deleteMobileTask(context: common.UIAbilityContext, id: number): Promise<void> {
    const name = taskFolder(id);
    const parent = context.filesDir + '/' + MOBILE_TASKS_DIR;
    if (await Workspace.mobileDirectory(parent) === undefined) return;
    const root = parent + '/' + name;
    if (await Workspace.mobileDirectory(root) === undefined) return;
    const items: Located[] = [];
    await Workspace.inspectMobileTree(root, 0, items);
    for (const item of items.reverse()) {
      const current = await fs.lstat(item.path);
      if (current.ino !== item.stat?.ino || current.isSymbolicLink()) throw new Error('任务目录已发生变化');
      if (current.isDirectory()) await fs.rmdir(item.path);
      else if (current.isFile()) await fs.unlink(item.path);
      else throw new Error('任务包含特殊文件');
    }
  }

  static async forkMobile(context: common.UIAbilityContext, sourceId: number, targetId: number, paths: string[]): Promise<void> {
    const sourceName = taskFolder(sourceId);
    const targetName = taskFolder(targetId);
    if (sourceId === targetId || !Array.isArray(paths)) throw new Error('附件复制参数无效');
    for (const path of paths) {
      if (!isImportCopy(path)) throw new Error('仅可复制已提交的附件');
    }
    const parent = context.filesDir + '/' + MOBILE_TASKS_DIR;
    const source = new Workspace();
    const target = new Workspace();
    source.root = parent + '/' + sourceName;
    target.root = parent + '/' + targetName;
    const sourceParent = await Workspace.mobileDirectory(parent);
    if (paths.length && sourceParent === undefined) throw new Error('附件任务不存在');
    if (sourceParent === undefined) await Workspace.directory(parent);
    const sourceStat = await Workspace.mobileDirectory(source.root);
    if (paths.length && sourceStat === undefined) throw new Error('附件任务不存在');
    if (sourceStat !== undefined) source.rootInode = sourceStat.ino;
    await fs.mkdir(target.root);
    const signal = new CancelToken();
    try {
      const stat = await Workspace.mobileDirectory(target.root);
      if (stat === undefined) throw new Error('新任务目录不存在');
      target.rootInode = stat.ino;
      await Workspace.directory(target.root + '/' + MOBILE_IMPORTS_DIR);
      for (const path of new Set<string>(paths)) {
        const loc = await source.locate(path, false, signal);
        if (!loc.stat?.isFile()) throw new Error('附件不是普通文件');
        const input = await fs.open(loc.path, fs.OpenMode.READ_ONLY | fs.OpenMode.NOFOLLOW | fs.OpenMode.NONBLOCK);
        let bytes: Uint8Array;
        try {
          if (!same(loc.stat, await fs.stat(input.fd))) throw new Error('附件已发生变化');
          bytes = await Workspace.fileBytes(input);
        } finally { await fs.close(input); }
        await target.save(path, bytes, signal);
      }
    } catch (error) {
      const current = await Workspace.mobileDirectory(target.root);
      if (current !== undefined) {
        if (current.ino !== target.rootInode) throw new Error('新任务目录已发生变化');
        await Workspace.deleteMobileTask(context, targetId);
      }
      throw error as Error;
    }
  }

  static async clearMobile(context: common.UIAbilityContext): Promise<void> {
    const parent = context.filesDir + '/' + MOBILE_TASKS_DIR;
    let stat: fs.Stat;
    try { stat = await fs.lstat(parent); } catch (e) {
      if ((e as BusinessError).code === 13900002) return;
      throw e as Error;
    }
    if (!stat.isDirectory() || stat.isSymbolicLink()) throw new Error('手机任务目录无效');
    const names = await fs.listFile(parent);
    for (const name of names) {
      if (/^task-[1-9][0-9]*$/.test(name) && Number.isSafeInteger(Number(name.slice(5))) && taskFolder(Number(name.slice(5))) === name) await Workspace.removeTree(parent + '/' + name, 0);
    }
  }

  private policy(uri: string): fileShare.PolicyInfo[] {
    return [{ uri: uri, operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE }];
  }
  async release(): Promise<void> {
    if (this.busy) throw new Error('工作区忙');
    if (this.uri && this.persistent) {
      await fileShare.revokePermission(this.policy(this.uri));
    }
    this.uri = '';
    this.root = '';
    this.persistent = false;
    this.mobile = false;
  }
  private async install(uri: string): Promise<void> {
    if (!uri.startsWith('file://')) throw new Error('仅支持本地目录');
    const parsed = new fileUri.FileUri(uri);
    if (parsed.isRemoteUri()) throw new Error('仅支持本地目录');
    const root = parsed.path.replace(/\/+$/, '');
    if (!root || !root.startsWith('/')) throw new Error('目录无效');
    const stat = await fs.lstat(root);
    if (!stat.isDirectory() || stat.isSymbolicLink()) throw new Error('请选择普通目录');
    await fs.listFile(root, { listNum: 1 });
    this.root = root;
    this.rootInode = stat.ino;
    this.uri = uri;
    this.mobile = false;
  }
  async choose(context: common.UIAbilityContext): Promise<void> {
    if (this.busy) throw new Error('工作区正在执行写入');
    const view = new picker.DocumentViewPicker(context);
    const options = new picker.DocumentSelectOptions();
    options.selectMode = picker.DocumentSelectMode.FOLDER;
    options.maxSelectNumber = 1;
    const selected = await view.select(options);
    if (!selected.length) return;
    if (this.busy) throw new Error('工作区正在执行写入');
    await this.install(selected[0]);
    this.persistent = false;
    try {
      await fileShare.persistPermission(this.policy(selected[0]));
      this.persistent = true;
    } catch (_) { /* 当前 Picker 会话授权仍可访问。 */ }
  }
  async restore(uri: string): Promise<void> {
    if (!uri || this.busy) return;
    try {
      await fileShare.activatePermission(this.policy(uri));
      await this.install(uri);
      this.persistent = true;
    } catch (_) {
      this.root = '';
      this.uri = '';
      this.persistent = false;
      this.mobile = false;
    }
  }
  private async locate(relative: string, allowMissing: boolean, signal: CancelToken): Promise<Located> {
    signal.check();
    if (!this.root) throw new Error('请先选择工作区');
    const root = this.root;
    const parts = safeParts(relative);
    const base = await fs.lstat(root);
    if (!base.isDirectory() || base.isSymbolicLink() || base.ino !== this.rootInode) throw new Error('工作区已发生变化，请重新授权');
    let path = root;
    let last = base;
    for (let i = 0; i < parts.length; i++) {
      signal.check();
      path += '/' + parts[i];
      try { last = await fs.lstat(path); }
      catch (e) {
        if (allowMissing && i === parts.length - 1 && (e as BusinessError).code === 13900002) return { path: path };
        throw e as Error;
      }
      if (last.isSymbolicLink() || (!last.isDirectory() && !last.isFile())) throw new Error('禁止访问链接及特殊文件');
      if (i < parts.length - 1 && !last.isDirectory()) throw new Error('中间路径不是目录');
    }
    signal.check();
    if (this.root !== root) throw new Error('工作区已切换');
    return { path: path, stat: last };
  }
  private async read(relative: string, signal: CancelToken): Promise<string> {
    if (this.mobile && !isMobileFile(relative)) throw new Error('手机任务仅支持办公文档格式');
    const location = await this.locate(relative, false, signal);
    const stat = location.stat;
    if (!stat || !stat.isFile() || stat.size > MAX_BYTES) throw new Error('不是普通文件或文件超过 2 MB');
    const file = await fs.open(location.path, fs.OpenMode.READ_ONLY | fs.OpenMode.NOFOLLOW | fs.OpenMode.NONBLOCK);
    try {
      const actual = await fs.stat(file.fd);
      if (!same(stat, actual) || !actual.isFile()) throw new Error('文件已经变化，请重试');
      const bytes = new Uint8Array(actual.size);
      let offset = 0;
      while (offset < actual.size) {
        signal.check();
        const buffer = new ArrayBuffer(Math.min(65536, actual.size - offset));
        const count = await fs.read(file.fd, buffer, { offset: offset });
        if (!count) throw new Error('读取时文件已变化');
        bytes.set(new Uint8Array(buffer, 0, count), offset);
        offset += count;
      }
      signal.check();
      if (!same(actual, await fs.stat(file.fd))) throw new Error('读取时文件已变化');
      if (!bytes.length) return '';
      const lower = relative.toLowerCase();
      if (lower.endsWith('.docx')) {
        const xmlBytes = readStoredOffice(bytes, 'word/document.xml');
        const xml = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(xmlBytes);
        return extractOfficeText(xml, true);
      }
      if (lower.endsWith('.xlsx')) {
        return extractXlsxWorkbookText(bytes);
      }
      if (lower.endsWith('.pptx')) {
        return extractPptxText(bytes);
      }
      if (lower.endsWith('.pdf')) {
        return extractPdfText(bytes);
      }
      if (bytes.includes(0)) throw new Error('只支持 UTF-8 文本读取');
      return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes);
    } finally { await fs.close(file); }
  }
  private async list(relative: string, signal: CancelToken): Promise<string> {
    const location = await this.locate(relative, false, signal);
    if (!location.stat?.isDirectory()) throw new Error('请选择目录');
    const names = await fs.listFile(location.path, { listNum: 501 });
    const results: string[] = [];
    for (const name of names.slice(0, 500)) {
      signal.check();
      try {
        safeParts(name);
        if (name === '.' || name.includes('/')) continue;
        const child = await this.locate((relative === '.' || !relative ? '' : relative + '/') + name, false, signal);
        results.push(child.stat?.isDirectory() ? name + '/' : name + ' (' + child.stat?.size + ' B)');
      } catch (_) { signal.check(); }
    }
    return results.join('\n') + (names.length > 500 ? '\n（仅列出前 500 项）' : '');
  }
  private async search(relative: string, query: string, signal: CancelToken): Promise<string> {
    if (!query || query.length > 200) throw new Error('请提供 1–200 字搜索词');
    const pending: string[] = [relative];
    const hits: string[] = [];
    let visited = 0;
    while (pending.length && visited < 2000 && hits.length < 100) {
      signal.check();
      const dir = pending.shift() as string;
      const location = await this.locate(dir, false, signal);
      if (!location.stat?.isDirectory()) throw new Error('搜索起点必须是目录');
      const names = await fs.listFile(location.path, { listNum: 500 });
      for (const name of names) {
        if (++visited > 2000 || hits.length >= 100) break;
        signal.check();
        try {
          safeParts(name);
          if (name === '.' || name.includes('/')) continue;
          const rel = (dir === '.' || !dir ? '' : dir + '/') + name;
          const child = await this.locate(rel, false, signal);
          if (name.toLowerCase().includes(query.toLowerCase())) hits.push(rel);
          else if (child.stat?.isFile() && child.stat.size <= 128 * 1024 && /\.(txt|md|csv|json|log|ts|js|html|xml|css)$/i.test(name)) {
            const content = await this.read(rel, signal);
            if (content.toLowerCase().includes(query.toLowerCase())) hits.push(rel);
          }
          if (child.stat?.isDirectory() && safeParts(rel).length < 16) pending.push(rel);
        } catch (_) { signal.check(); }
      }
    }
    return (hits.length ? hits.join('\n') : '未发现匹配项') + '\n（最多检查 2000 项，返回 100 项）';
  }
  private async save(relative: string, bytes: Uint8Array, signal: CancelToken, expected?: fs.Stat, importing: boolean = false): Promise<string> {
    if (this.mobile && (!isMobileFile(relative) || (!importing && safeParts(relative)[0] === MOBILE_IMPORTS_DIR))) throw new Error('手机任务仅支持创建或修改办公文档，请将结果保存为独立文件');
    if (!safeParts(relative).length || bytes.length > MAX_BYTES) throw new Error('输出路径无效或数据过大');
    const dest = importing ? await this.locatePending(relative, true, signal) : await this.locate(relative, true, signal);
    if (dest.stat && (!expected || !dest.stat.isFile() || !same(dest.stat, expected))) throw new Error('目标已存在或已被修改');
    if (!dest.stat && expected) throw new Error('目标已被移除');
    const temp = dest.path.slice(0, dest.path.lastIndexOf('/') + 1) + '.harmony-' + util.generateRandomUUID(false);
    let created = false;
    try {
      let existed = false;
      try { existed = await fs.access(temp); } catch (e) {
        if ((e as BusinessError).code !== 13900002) throw e as Error;
      }
      if (existed) throw new Error('临时文件冲突');
      const file = await fs.open(temp, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.NOFOLLOW);
      created = true;
      try {
        let offset = 0;
        while (offset < bytes.length) {
          signal.check();
          const chunk = bytes.slice(offset, offset + 65536);
          const written = await fs.write(file.fd, chunk.buffer as ArrayBuffer, { offset: offset });
          if (written <= 0) throw new Error('写入失败');
          offset += written;
        }
        await fs.fsync(file.fd);
      } finally { await fs.close(file); }
      const current = importing ? await this.locatePending(relative, true, signal) : await this.locate(relative, true, signal);
      if (current.path !== dest.path || (expected ? (!current.stat || !same(current.stat, expected)) : !!current.stat)) throw new Error('写入前文件已发生变化');
      signal.check();
      if (expected) await fs.rename(temp, dest.path);
      else await fs.moveFile(temp, dest.path, 1);
      created = false;
      return '已保存 ' + relative + '（' + bytes.length + ' 字节）';
    } finally { if (created) { try { await fs.unlink(temp); } catch (_) {} } }
  }
  private async writeGuard(fn: () => Promise<string>, signal: CancelToken): Promise<string> {
    signal.check();
    if (this.busy) throw new Error('另一个写入操作正在执行');
    this.busy = true;
    try { return await fn(); } finally { this.busy = false; }
  }
  tools(): Tool[] {
    return [
      { name: 'list_dir', description: '列出工作区目录中的文件，根目录使用 .', parameters: ROOT_SCHEMA, risk: 'read', run: (a, s) => this.list(required(parse(a).path), s) },
      { name: 'read_file', description: '读取 UTF-8 文本及 DOCX/XLSX（全部工作表）/PPTX/PDF，最大 2 MB，使用 offset 和 limit 分页，最多 15000 字符', parameters: '{"type":"object","properties":{"path":{"type":"string"},"offset":{"type":"integer","minimum":0},"limit":{"type":"integer","minimum":1,"maximum":15000}},"required":["path"]}', risk: 'read', run: async (a, s) => { const arg = parse(a); const offset = arg.offset ?? 0; const limit = arg.limit ?? 15000; if (!Number.isInteger(offset) || offset < 0 || !Number.isInteger(limit) || limit < 1 || limit > 15000) throw new Error('分页参数无效'); const value = await this.read(required(arg.path), s); const end = Math.min(offset + limit, value.length); return value.slice(offset, end) + (end < value.length ? '\n（下一页 offset=' + end + '，总字符数=' + value.length + '）' : ''); } },
      { name: 'search_files', description: '递归按名称或小型 UTF-8 文本内容查找，不区分大小写', parameters: '{"type":"object","properties":{"path":{"type":"string"},"query":{"type":"string"}},"required":["path","query"]}', risk: 'read', run: (a, s) => { const arg = parse(a); return this.search(required(arg.path), required(arg.query), s); } },
      { name: 'write_file', description: this.mobile ? '创建独立 UTF-8 文本产物，使用非 attachments/ 路径；修改导入附件时先读取内容再另存新文件，不覆盖原文件' : '创建新的 UTF-8 文本文件，禁止覆盖已有文件', parameters: '{"type":"object","properties":{"path":{"type":"string"},"content":{"type":"string"}},"required":["path","content"]}', risk: 'write', run: (a, s) => this.writeGuard(() => { const arg = parse(a); const path = required(arg.path); if (this.mobile && /\.(docx|xlsx)$/i.test(path)) throw new Error('请使用 Office 文档生成工具'); return this.save(path, encodeUtf8(required(arg.content)), s); }, s) },
      { name: 'edit_file', description: this.mobile ? '精确替换任务已生成文本中的唯一原文；attachments/ 导入副本只读，须用 read_file 后 write_file 另存修订文件' : '精确替换普通 UTF-8 文本文件中唯一匹配的原文', parameters: '{"type":"object","properties":{"path":{"type":"string"},"oldText":{"type":"string"},"newText":{"type":"string"}},"required":["path","oldText","newText"]}', risk: 'write', run: (a, s) => this.writeGuard(async () => { const arg = parse(a); const path = required(arg.path); if (/\.(docx|xlsx)$/i.test(path)) throw new Error('Office 文件不支持文本替换'); const initial = await this.locate(path, false, s); const stat = initial.stat; if (!stat?.isFile()) throw new Error('不是普通文件'); const before = await this.read(path, s); const next = replaceOnce(before, required(arg.oldText), required(arg.newText)); return this.save(path, encodeUtf8(next), s, stat); }, s) },
      { name: 'make_dir', description: '新建一级目录，父目录必须存在', parameters: ROOT_SCHEMA, risk: 'write', run: (a, s) => this.writeGuard(async () => { const relative = required(parse(a).path); if (this.mobile && safeParts(relative)[0] === MOBILE_IMPORTS_DIR) throw new Error('附件目录仅用于导入文件'); const loc = await this.locate(relative, true, s); if (loc.stat) throw new Error('目录已存在'); s.check(); await fs.mkdir(loc.path); return '已创建目录 ' + relative; }, s) },
      { name: 'create_docx', description: this.mobile ? '从标题与段落生成独立的新 Word 文档，路径不能在 attachments/，文件名以 .docx 结尾' : '从标题与段落生成新 Word 文档，文件名以 .docx 结尾', parameters: '{"type":"object","properties":{"path":{"type":"string"},"title":{"type":"string"},"paragraphs":{"type":"array","items":{"type":"string"}}},"required":["path","title","paragraphs"]}', risk: 'write', run: (a, s) => this.writeGuard(() => { const arg = parse(a); const path = required(arg.path); if (!path.toLowerCase().endsWith('.docx') || !arg.paragraphs) throw new Error('Word 参数无效'); return this.save(path, makeDocx(required(arg.title), arg.paragraphs), s); }, s) },
      { name: 'create_xlsx', description: this.mobile ? '从二维单元格数据生成独立的新 Excel 文档，路径不能在 attachments/，文件名以 .xlsx 结尾' : '从二维单元格数据生成新 Excel 文档，文件名以 .xlsx 结尾', parameters: '{"type":"object","properties":{"path":{"type":"string"},"sheetName":{"type":"string"},"rows":{"type":"array","items":{"type":"array","items":{"type":["string","number","boolean","null"]}}}},"required":["path","sheetName","rows"]}', risk: 'write', run: (a, s) => this.writeGuard(() => { const arg = parse(a); const path = required(arg.path); if (!path.toLowerCase().endsWith('.xlsx') || !arg.rows) throw new Error('Excel 参数无效'); return this.save(path, makeXlsx(required(arg.sheetName), arg.rows), s); }, s) }
    ];
  }
}






