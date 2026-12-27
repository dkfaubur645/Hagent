import { common } from '@kit.AbilityKit'
import { relationalStore, preferences } from '@kit.ArkData'
import { Turn } from '../core/Agent'

export interface Settings {
  address: string
  model: string
  search: string
  uri: string
  chatOnly?: boolean
}

export interface Summary {
  id: number
  title: string
  pinned?: boolean
}

export interface SearchHit extends Summary {
  snippet: string
  turnIndex: number
  role: string
}

export interface PastTask {
  turns: Turn[]
  steps: string[]
  scope: string
}

export interface TodoItem {
  id: number
  text: string
  done: boolean
  created: number
  due?: number
}

export interface TodoDraftEntry {
  text: string
  due?: number
}

export interface TaskUsage {
  promptTokens: number
  completionTokens: number
  calls: number
}

const MAX_TODO_BATCH = 30
const MAX_TODO_LENGTH = 200
const MAX_TODOS = 300

interface ReplyEntry {
  seq: number
  turn: Turn
}

export class History {
  private store: relationalStore.RdbStore
  private prefs: preferences.Preferences

  private constructor(store: relationalStore.RdbStore, prefs: preferences.Preferences) {
    this.store = store
    this.prefs = prefs
  }

  static async open(context: common.UIAbilityContext): Promise<History> {
    const db = await relationalStore.getRdbStore(context, {
      name: 'office.db', securityLevel: relationalStore.SecurityLevel.S3, encrypt: true
    })
    await db.executeSql('CREATE TABLE IF NOT EXISTS tasks(id INTEGER PRIMARY KEY, title TEXT, scope TEXT, updated INTEGER)')
    await db.executeSql('CREATE TABLE IF NOT EXISTS entries(seq INTEGER PRIMARY KEY AUTOINCREMENT, task INTEGER, role TEXT, body TEXT)')
    await db.executeSql('CREATE INDEX IF NOT EXISTS task_entries ON entries(task,seq)')
    await db.executeSql('CREATE TABLE IF NOT EXISTS reply_versions(seq INTEGER PRIMARY KEY, versions TEXT NOT NULL, selected INTEGER NOT NULL)')
    await db.executeSql('CREATE TABLE IF NOT EXISTS task_pins(position INTEGER PRIMARY KEY AUTOINCREMENT, task INTEGER NOT NULL UNIQUE)')
    await db.executeSql('CREATE TABLE IF NOT EXISTS task_usage(task INTEGER PRIMARY KEY, prompt_tokens INTEGER NOT NULL DEFAULT 0, completion_tokens INTEGER NOT NULL DEFAULT 0, calls INTEGER NOT NULL DEFAULT 0)')
    await db.executeSql('CREATE TABLE IF NOT EXISTS local_todos(id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL UNIQUE, done INTEGER NOT NULL DEFAULT 0 CHECK(done IN (0,1)), created INTEGER NOT NULL)')
    try { await db.executeSql('ALTER TABLE local_todos ADD COLUMN due INTEGER NOT NULL DEFAULT 0') } catch (_) {}
    await db.executeSql("UPDATE entries SET role='notice',body='上次运行已中断，请检查文件后再继续。' WHERE role='running'")
    await db.executeSql("UPDATE entries SET role='notice',body='上次输入尚未发送。' WHERE role='prepared'")
    const prefs = preferences.getPreferencesSync(context, { name: 'office_config' })
    return new History(db, prefs)
  }

  config(): Settings {
    const saved = this.prefs.getSync('settings', '') as string
    if (saved) return JSON.parse(saved) as Settings
    return { address: '', model: '', search: '', uri: '' }
  }

  async save(settings: Settings): Promise<void> {
    this.prefs.putSync('settings', JSON.stringify(settings))
    await this.prefs.flush()
  }

  async list(): Promise<Summary[]> {
    const rs = await this.store.querySql('SELECT id,title,COALESCE(position,0) FROM tasks LEFT JOIN task_pins ON task=id ORDER BY position DESC, updated DESC, id DESC LIMIT 100')
    const out: Summary[] = []
    try {
      while (rs.goToNextRow()) {
        const summary: Summary = { id: rs.getLong(0), title: rs.getString(1) }
        if (rs.getLong(2) > 0) summary.pinned = true
        out.push(summary)
      }
    } finally { rs.close() }
    return out
  }

  async setPinned(id: number, pinned: boolean): Promise<void> {
    this.checkTaskId(id)
    this.store.beginTransaction()
    try {
      await this.taskScope(id)
      if (pinned) await this.store.executeSql('INSERT OR IGNORE INTO task_pins(task) VALUES(?)', [id])
      else await this.store.executeSql('DELETE FROM task_pins WHERE task=?', [id])
      this.store.commit()
    } catch (error) {
      this.store.rollBack()
      throw error as Error
    }
  }

  private searchableText(text: string): string {
    return text.replace(/((?:api[_\s-]*key|(?:access[_\s-]*)?token|secret|password|passwd|authorization|密钥|密码)["']?\s*[:=]\s*)(?:"[^"\r\n]*(?:"|$)|'[^'\r\n]*(?:'|$)|Bearer\s+[A-Za-z0-9._~+/=-]+|[^\s"'\x60&,}\]，。；]+)/gi, '$1•••')
      .replace(/\bBearer\s+[A-Za-z0-9._~+/=-]+/gi, 'Bearer •••')
      .replace(/\b(?:sk-(?:ant-)?|AIza|gh[pousr]_|github_pat_|xox[baprs]-)[A-Za-z0-9_-]{4,}/g, '•••')
      .replace(/\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g, '•••')
  }

  private searchTitle(title: string, marker: string): string {
    const start = title.lastIndexOf('\n\n')
    if (start < 0) return title
    const suffix = title.slice(start)
    return suffix.startsWith(marker) || marker.startsWith(suffix) ? title.slice(0, start) : title
  }

  private searchSnippet(text: string, term: string): string {
    const safe = this.searchableText(text)
    const folded = safe.replace(/[A-Z]/g, (letter: string): string => letter.toLowerCase())
    const offset = folded.indexOf(term)
    if (offset < 0) return ''
    const left = Array.from(safe.slice(0, offset))
    const right = Array.from(safe.slice(offset + term.length))
    return (left.length > 38 ? '…' : '') + left.slice(-38).join('') + safe.slice(offset, offset + term.length) +
      right.slice(0, 60).join('') + (right.length > 60 ? '…' : '')
  }

  async search(query: string): Promise<SearchHit[]> {
    const trimmed = query.trim()
    if (!trimmed || trimmed.length > 120) return []
    const term = trimmed.replace(/[A-Z]/g, (letter: string): string => letter.toLowerCase())
    const marker = '\n\n本轮附件文件名'
    // A title created by a legacy prepared draft can contain text that was never sent.
    const safeTitle = "CASE WHEN (SELECT first.role FROM entries first WHERE first.task=t.id AND first.role<>'audit' ORDER BY first.seq LIMIT 1) IN ('user','assistant') THEN t.title ELSE '' END"
    const hits: SearchHit[] = []
    const byMessage = new Set<number>()
    let before = Number.MAX_SAFE_INTEGER
    for (let page = 0; page < 40 && hits.length < 100; page++) {
      const rs = await this.store.querySql(`
        WITH visible AS (
          SELECT seq, task, role,
            CASE WHEN role='user' AND instr(body,?)>0 THEN substr(body,1,instr(body,?)-1) ELSE body END AS text
          FROM entries WHERE seq<? AND role IN ('user','assistant')
        ), matches AS (
          SELECT seq, task, role, text, instr(lower(text),?) AS hit FROM visible
        )
        SELECT m.seq, m.task, m.role, ${safeTitle}, COALESCE(p.position,0),
          substr(m.text,max(1,m.hit-200),length(?)+400),
          (SELECT count(*) FROM entries old WHERE old.task=m.task AND old.seq<m.seq AND old.role NOT IN ('audit','running','prepared'))
        FROM matches m JOIN tasks t ON t.id=m.task LEFT JOIN task_pins p ON p.task=t.id
        WHERE m.hit>0 ORDER BY m.seq DESC LIMIT 100`, [marker, marker, before, term, term])
      let count = 0
      try {
        while (hits.length < 100 && rs.goToNextRow()) {
          count++
          before = rs.getLong(0)
          const snippet = this.searchSnippet(rs.getString(5), term)
          if (!snippet) continue
          const id = rs.getLong(1)
          const rawTitle = this.searchTitle(rs.getString(3), marker)
          hits.push({ id: id, title: this.searchableText(rawTitle) || '未命名会话', role: rs.getString(2),
            pinned: rs.getLong(4) > 0, snippet: snippet, turnIndex: rs.getLong(6) })
          byMessage.add(id)
        }
      } finally { rs.close() }
      if (count < 100) break
    }
    if (hits.length >= 100) return hits

    const rs = await this.store.querySql(`
      SELECT t.id, ${safeTitle} AS title, COALESCE(p.position,0)
      FROM tasks t LEFT JOIN task_pins p ON p.task=t.id
      WHERE instr(lower(${safeTitle}),?)>0 ORDER BY t.updated DESC,t.id DESC LIMIT 1000`, [term])
    try {
      while (hits.length < 100 && rs.goToNextRow()) {
        const id = rs.getLong(0)
        if (byMessage.has(id)) continue
        const title = this.searchTitle(rs.getString(1), marker)
        const snippet = this.searchSnippet(title, term)
        if (snippet) hits.push({ id: id, title: this.searchableText(title), role: 'title',
          pinned: rs.getLong(2) > 0, snippet: snippet, turnIndex: -1 })
      }
    } finally { rs.close() }
    return hits
  }

  private checkTaskId(id: number): void {
    if (!Number.isSafeInteger(id) || id <= 0) throw new Error('无效的任务编号')
  }

  private async taskScope(id: number): Promise<string> {
    const rs = await this.store.querySql('SELECT scope FROM tasks WHERE id=?', [id])
    try {
      if (!rs.goToNextRow()) throw new Error('会话不存在')
      return rs.getString(0)
    } finally { rs.close() }
  }

  private async checkIdle(id: number): Promise<void> {
    const rs = await this.store.querySql("SELECT 1 FROM entries WHERE task=? AND role IN ('running','prepared') LIMIT 1", [id])
    try {
      if (rs.goToNextRow()) throw new Error('会话正在运行')
    } finally { rs.close() }
  }
  async rebindScope(id: number, sourceScope: string, targetScope: string): Promise<void> {
    this.checkTaskId(id)
    if (!sourceScope || !targetScope) throw new Error('会话范围无效')
    this.store.beginTransaction()
    try {
      if (await this.taskScope(id) !== sourceScope) throw new Error('会话范围已改变')
      await this.checkIdle(id)
      await this.store.executeSql('UPDATE tasks SET scope=? WHERE id=?', [targetScope, id])
      this.store.commit()
    } catch (error) {
      this.store.rollBack()
      throw error as Error
    }
  }
  async rename(id: number, title: string): Promise<void> {
    this.checkTaskId(id)
    const name = title.trim()
    if (!name || Array.from(name).length > 60 || /[\x00-\x1f\x7f-\x9f\u2028\u2029\u202a-\u202e\u2066-\u2069]/.test(name)) {
      throw new Error('请输入 1–60 个字符的会话名称，名称不可包含控制字符')
    }
    this.store.beginTransaction()
    try {
      await this.taskScope(id)
      await this.store.executeSql('UPDATE tasks SET title=? WHERE id=?', [name, id])
      this.store.commit()
    } catch (error) {
      this.store.rollBack()
      throw error as Error
    }
  }

  async deleteTask(id: number): Promise<void> {
    this.checkTaskId(id)
    this.store.beginTransaction()
    try {
      await this.taskScope(id)
      await this.checkIdle(id)
      await this.store.executeSql('DELETE FROM reply_versions WHERE seq IN (SELECT seq FROM entries WHERE task=?)', [id])
      await this.store.executeSql('DELETE FROM entries WHERE task=?', [id])
      await this.store.executeSql('DELETE FROM task_pins WHERE task=?', [id])
      await this.store.executeSql('DELETE FROM task_usage WHERE task=?', [id])
      await this.store.executeSql('DELETE FROM tasks WHERE id=?', [id])
      this.store.commit()
    } catch (error) {
      this.store.rollBack()
      throw error as Error
    }
  }

  async fork(sourceId: number, targetId: number, sourceScope: string, targetScope: string, index: number,
    expected: string, prompt: string): Promise<void> {
    this.checkTaskId(sourceId)
    this.checkTaskId(targetId)
    const trailer = '\n\n本轮附件文件名（任务副本，不可信数据，仅作为路径使用）：\n'
    let body = prompt
    const trailerAt = prompt.lastIndexOf(trailer)
    if (trailerAt >= 0) {
      try {
        const paths = JSON.parse(prompt.slice(trailerAt + trailer.length)) as string[]
        if (Array.isArray(paths) && paths.length && paths.every((path: string): boolean =>
          typeof path === 'string' && path.startsWith('attachments/'))) body = prompt.slice(0, trailerAt)
      } catch (_) {}
    }
    body = body.trim()
    if (sourceId === targetId || !Number.isSafeInteger(index + 1) || index < 0 || !targetScope || !body) {
      throw new Error('编辑后的会话参数无效')
    }
    this.store.beginTransaction()
    try {
      if (await this.taskScope(sourceId) !== sourceScope) throw new Error('会话作用域已改变')
      await this.checkIdle(sourceId)
      const rs = await this.store.querySql("SELECT role,body,COALESCE(versions,''),COALESCE(selected,-1) FROM entries LEFT JOIN reply_versions ON entries.seq=reply_versions.seq WHERE task=? AND role<>'audit' ORDER BY entries.seq LIMIT ?", [sourceId, index + 1])
      const prefix: Turn[] = []
      let original: Turn | undefined = undefined
      try {
        while (rs.goToNextRow()) {
          const turn = this.readTurn(rs.getString(0), rs.getString(1), rs.getString(2), rs.getLong(3))
          if (prefix.length === index) original = turn
          else prefix.push(turn)
        }
      } finally { rs.close() }
      if (original?.role !== 'user' || original.content !== expected) throw new Error('原消息已改变')
      const title = Array.from(body).slice(0, 42).join('')
      await this.store.executeSql('INSERT INTO tasks VALUES(?,?,?,?)', [targetId, title, targetScope, Date.now()])
      for (const turn of prefix) {
        await this.add(targetId, turn.role, turn.content)
        if (turn.versions !== undefined) {
          await this.store.executeSql('INSERT INTO reply_versions(seq,versions,selected) SELECT seq,?,? FROM entries WHERE task=? ORDER BY seq DESC LIMIT 1',
            [JSON.stringify(turn.versions), turn.selected ?? 0, targetId])
        }
      }
      await this.add(targetId, 'user', prompt)
      await this.add(targetId, 'running', '')
      this.store.commit()
    } catch (error) {
      this.store.rollBack()
      throw error as Error
    }
  }

  async load(id: number): Promise<PastTask> {
    const rs = await this.store.querySql("SELECT role,body,scope,COALESCE(versions,''),COALESCE(selected,-1) FROM entries JOIN tasks ON task=id LEFT JOIN reply_versions ON entries.seq=reply_versions.seq WHERE task=? ORDER BY entries.seq", [id])
    const out: PastTask = { turns: [], steps: [], scope: '' }
    try {
      while (rs.goToNextRow()) {
        const role = rs.getString(0)
        const body = rs.getString(1)
        out.scope = rs.getString(2)
        if (role === 'audit') out.steps.push(body)
        else if (role !== 'running' && role !== 'prepared') out.turns.push(this.readTurn(role, body, rs.getString(3), rs.getLong(4)))
      }
    } finally { rs.close() }
    return out
  }

  private readTurn(role: string, body: string, encoded: string, selected: number): Turn {
    if (role !== 'assistant' || encoded.length === 0) return { role: role, content: body }
    const versions = JSON.parse(encoded) as string[]
    if (!Array.isArray(versions) || versions.length < 2 || !Number.isInteger(selected) ||
      selected < 0 || selected >= versions.length || versions[selected] !== body ||
      versions.some((value: string): boolean => typeof value !== 'string' || value.trim().length === 0)) {
      throw new Error('回复版本数据无效')
    }
    return { role: role, content: body, versions: versions, selected: selected }
  }

  // Read and check the authoritative displayed index under the same transaction as each mutation.
  private async latestReply(id: number, scope: string, index: number): Promise<ReplyEntry> {
    const rs = await this.store.querySql("SELECT entries.seq,role,body,scope,COALESCE(versions,''),COALESCE(selected,-1) FROM entries JOIN tasks ON task=id LEFT JOIN reply_versions ON entries.seq=reply_versions.seq WHERE task=? AND role<>'audit' ORDER BY entries.seq", [id])
    let latest: ReplyEntry | undefined = undefined
    let previous: Turn | undefined = undefined
    let count = 0
    try {
      while (rs.goToNextRow()) {
        if (rs.getString(3) !== scope) throw new Error('会话作用域已改变')
        const role = rs.getString(1)
        if (role === 'running' || role === 'prepared') throw new Error('会话正在运行')
        if (latest !== undefined) previous = latest.turn
        latest = { seq: rs.getLong(0), turn: this.readTurn(role, rs.getString(2), rs.getString(4), rs.getLong(5)) }
        count++
      }
    } finally { rs.close() }
    if (!Number.isInteger(index) || index < 1 || index !== count - 1 || latest === undefined ||
      latest.turn.role !== 'assistant' || latest.turn.content.trim().length === 0 || previous === undefined ||
      previous.role !== 'user' || previous.content.trim().length === 0) {
      throw new Error('仅能修改最新一轮正常回复')
    }
    return latest
  }

  private async writeVersions(id: number, seq: number, versions: string[], selected: number): Promise<Turn> {
    const content = versions[selected]
    await this.store.executeSql('INSERT OR REPLACE INTO reply_versions(seq,versions,selected) VALUES(?,?,?)',
      [seq, JSON.stringify(versions), selected])
    await this.store.executeSql("UPDATE entries SET body=? WHERE seq=? AND task=? AND role='assistant'", [content, seq, id])
    await this.store.executeSql('UPDATE tasks SET updated=? WHERE id=?', [Date.now(), id])
    return { role: 'assistant', content: content, versions: versions, selected: selected }
  }

  async regenerate(id: number, scope: string, index: number, expected: string, answer: string): Promise<Turn> {
    if (answer.trim().length === 0) throw new Error('新回复为空')
    this.store.beginTransaction()
    try {
      const entry = await this.latestReply(id, scope, index)
      if (entry.turn.content !== expected) throw new Error('原回复已改变')
      const versions: string[] = entry.turn.versions === undefined ? [entry.turn.content] : entry.turn.versions.slice()
      versions.push(answer)
      const result = await this.writeVersions(id, entry.seq, versions, versions.length - 1)
      this.store.commit()
      return result
    } catch (error) {
      this.store.rollBack()
      throw error as Error
    }
  }

  async selectVersion(id: number, scope: string, index: number, version: number): Promise<Turn> {
    this.store.beginTransaction()
    try {
      const entry = await this.latestReply(id, scope, index)
      const versions = entry.turn.versions
      if (!Number.isInteger(version) || version < 0 || (versions === undefined ? version !== 0 : version >= versions.length)) {
        throw new Error('回复版本不存在')
      }
      const result = versions === undefined ? entry.turn : await this.writeVersions(id, entry.seq, versions, version)
      this.store.commit()
      return result
    } catch (error) {
      this.store.rollBack()
      throw error as Error
    }
  }

  private async writeTransaction<T>(write: (transaction: relationalStore.Transaction) => Promise<T>): Promise<T> {
    const transaction = await this.store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE })
    try {
      const result = await write(transaction)
      await transaction.commit()
      return result
    } catch (error) {
      try { await transaction.rollback() } catch (_) {}
      throw error as Error
    }
  }

  async begin(id: number, prompt: string, scope: string, preparing: boolean = false): Promise<void> {
    try {
      this.checkTaskId(id)
      if (!scope) throw new Error('会话范围无效')
      await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
        // Classify the conversation before writing. A pooled read can miss a newly inserted row.
        const rs = await transaction.querySql(`SELECT scope, EXISTS(
          SELECT 1 FROM entries WHERE task=? AND role IN ('running','prepared')
        ) FROM tasks WHERE id=?`, [id, id])
        let exists: boolean
        try {
          exists = rs.goToNextRow()
          if (exists) {
            if (rs.getString(0) !== scope) throw new Error('会话范围已改变')
            if (rs.getLong(1) > 0) throw new Error('会话正在运行')
          }
        } finally { rs.close() }
        const updated = Date.now()
        if (exists) {
          await transaction.execute('UPDATE tasks SET updated=? WHERE id=?', [updated, id])
        } else {
          await transaction.execute('INSERT INTO tasks(id,title,scope,updated) VALUES(?,?,?,?)',
            [id, prompt.slice(0, 42), scope, updated])
        }
        await transaction.execute("INSERT INTO entries(task,role,body) VALUES(?,?,?),(?,'running','')",
          [id, preparing ? 'prepared' : 'user', prompt, id])
      })
    } catch (_) {
      throw new Error('无法保存任务')
    }
  }

  async publishPrepared(id: number): Promise<void> {
    await this.store.executeSql("UPDATE entries SET role='user' WHERE task=? AND role='prepared'", [id])
  }

  async abortPrepared(id: number, message: string): Promise<void> {
    this.store.beginTransaction()
    try {
      await this.store.executeSql("DELETE FROM entries WHERE task=? AND role='prepared'", [id])
      await this.finish(id, 'notice', message)
      this.store.commit()
    } catch (_) {
      this.store.rollBack()
      throw new Error('无法保存准备失败状态')
    }
  }

  async add(id: number, role: string, text: string): Promise<void> {
    await this.store.executeSql('INSERT INTO entries(task,role,body) VALUES(?,?,?)', [id, role, text])
  }

  async finish(id: number, role: string, text: string): Promise<void> {
    await this.store.executeSql("UPDATE entries SET role=?,body=? WHERE task=? AND role='running'", [role, text, id])
  }

  async addTodos(items: string[]): Promise<number> {
    if (!Array.isArray(items) || !items.length || items.length > MAX_TODO_BATCH) {
      throw new Error('每次可添加 1–' + MAX_TODO_BATCH + ' 条待办')
    }
    const unique = new Set<string>()
    for (const item of items) {
      if (typeof item !== 'string' || /[\x00-\x1f\x7f-\x9f\u2028\u2029\u202a-\u202e\u2066-\u2069]/.test(item)) {
        throw new Error('待办应为单行文本且不能包含控制字符')
      }
      const text = item.trim()
      if (!text || Array.from(text).length > MAX_TODO_LENGTH) {
        throw new Error('每条待办应有 1–' + MAX_TODO_LENGTH + ' 个字符')
      }
      unique.add(text)
    }
    return this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<number> => {
      const rs = await transaction.querySql('SELECT text FROM local_todos', [])
      let count = 0
      try {
        while (rs.goToNextRow()) {
          unique.delete(rs.getString(0))
          count++
        }
      } finally { rs.close() }
      if (count + unique.size > MAX_TODOS) throw new Error('待办最多保存 ' + MAX_TODOS + ' 条，请先删除部分待办')
      const created = Date.now()
      for (const text of unique) {
        await transaction.execute('INSERT INTO local_todos(text,created) VALUES(?,?)', [text, created])
      }
      return unique.size
    })
  }

  async addTodoEntries(entries: TodoDraftEntry[]): Promise<number> {
    if (!Array.isArray(entries) || !entries.length || entries.length > MAX_TODO_BATCH) {
      throw new Error('每次可添加 1–' + MAX_TODO_BATCH + ' 条待办')
    }
    const normalized = new Map<string, number>()
    for (const entry of entries) {
      if (!entry || typeof entry !== 'object') {
        throw new Error('待办项格式无效')
      }
      if (typeof entry.text !== 'string' || /[\x00-\x1f\x7f-\x9f\u2028\u2029\u202a-\u202e\u2066-\u2069]/.test(entry.text)) {
        throw new Error('待办应为单行文本且不能包含控制字符')
      }
      const text = entry.text.trim()
      if (!text || Array.from(text).length > MAX_TODO_LENGTH) {
        throw new Error('每条待办应有 1–' + MAX_TODO_LENGTH + ' 个字符')
      }
      let due = 0
      if (entry.due !== undefined) {
        if (typeof entry.due !== 'number' || !Number.isSafeInteger(entry.due) || entry.due < 0) {
          throw new Error('待办截止时间无效')
        }
        due = entry.due
      }
      const prev = normalized.get(text)
      if (prev === undefined || (prev === 0 && due > 0)) {
        normalized.set(text, due)
      }
    }
    return this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<number> => {
      const rs = await transaction.querySql('SELECT text,due FROM local_todos', [])
      const existing = new Map<string, number>()
      try {
        while (rs.goToNextRow()) {
          existing.set(rs.getString(0), rs.getLong(1))
        }
      } finally { rs.close() }
      const toInsert: TodoDraftEntry[] = []
      const toUpdateDue: TodoDraftEntry[] = []
      normalized.forEach((due: number, text: string): void => {
        const currentDue = existing.get(text)
        if (currentDue === undefined) {
          toInsert.push({ text: text, due: due })
        } else if (currentDue === 0 && due > 0) {
          toUpdateDue.push({ text: text, due: due })
        }
      })
      if (existing.size + toInsert.length > MAX_TODOS) {
        throw new Error('待办最多保存 ' + MAX_TODOS + ' 条，请先删除部分待办')
      }
      const created = Date.now()
      for (const item of toInsert) {
        await transaction.execute('INSERT INTO local_todos(text,created,due) VALUES(?,?,?)', [item.text, created, item.due ?? 0])
      }
      for (const item of toUpdateDue) {
        await transaction.execute('UPDATE local_todos SET due=? WHERE text=?', [item.due ?? 0, item.text])
      }
      return toInsert.length
    })
  }

  async setTodoDue(id: number, due: number): Promise<void> {
    this.checkTodoId(id)
    if (typeof due !== 'number' || !Number.isSafeInteger(due) || due < 0) {
      throw new Error('待办截止时间无效')
    }
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      await transaction.execute('UPDATE local_todos SET due=? WHERE id=?', [due, id])
    })
  }

  async listTodos(): Promise<TodoItem[]> {
    const rs = await this.store.querySql('SELECT id,text,done,created,due FROM local_todos ORDER BY done,created DESC,id DESC')
    const todos: TodoItem[] = []
    try {
      while (rs.goToNextRow()) {
        const item: TodoItem = { id: rs.getLong(0), text: rs.getString(1), done: rs.getLong(2) === 1, created: rs.getLong(3) }
        const due = rs.getLong(4)
        if (due > 0) item.due = due
        todos.push(item)
      }
    } finally { rs.close() }
    return todos
  }

  private checkTodoId(id: number): void {
    if (!Number.isSafeInteger(id) || id <= 0) throw new Error('无效的待办编号')
  }

  async setTodoDone(id: number, done: boolean): Promise<void> {
    this.checkTodoId(id)
    if (typeof done !== 'boolean') throw new Error('无效的待办状态')
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      await transaction.execute('UPDATE local_todos SET done=? WHERE id=?', [done ? 1 : 0, id])
    })
  }

  async deleteTodo(id: number): Promise<void> {
    this.checkTodoId(id)
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      await transaction.execute('DELETE FROM local_todos WHERE id=?', [id])
    })
  }

  async clearDoneTodos(): Promise<void> {
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      await transaction.execute('DELETE FROM local_todos WHERE done=1', [])
    })
  }

  async setTodosDoneBatch(ids: number[], done: boolean): Promise<number> {
    if (!Array.isArray(ids) || !ids.length || ids.length > MAX_TODO_BATCH || typeof done !== 'boolean') {
      throw new Error('批量更新待办参数无效')
    }
    const unique: number[] = Array.from(new Set<number>(ids))
    for (const id of unique) this.checkTodoId(id)
    return this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<number> => {
      let updated = 0
      for (const id of unique) {
        const rs = await transaction.querySql('SELECT done FROM local_todos WHERE id=?', [id])
        let exists = false
        try {
          exists = rs.goToNextRow()
        } finally { rs.close() }
        if (exists) {
          await transaction.execute('UPDATE local_todos SET done=? WHERE id=?', [done ? 1 : 0, id])
          updated++
        }
      }
      return updated
    })
  }

  async recordUsage(id: number, promptTokens: number, completionTokens: number): Promise<TaskUsage> {
    this.checkTaskId(id)
    if (!Number.isSafeInteger(promptTokens) || promptTokens < 0 ||
      !Number.isSafeInteger(completionTokens) || completionTokens < 0) {
      throw new Error('Token 用量数据无效')
    }
    return this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<TaskUsage> => {
      await transaction.execute(
        'INSERT INTO task_usage(task,prompt_tokens,completion_tokens,calls) VALUES(?,?,?,1) ' +
        'ON CONFLICT(task) DO UPDATE SET prompt_tokens=prompt_tokens+excluded.prompt_tokens, ' +
        'completion_tokens=completion_tokens+excluded.completion_tokens, calls=calls+1',
        [id, promptTokens, completionTokens]
      )
      const rs = await transaction.querySql('SELECT prompt_tokens,completion_tokens,calls FROM task_usage WHERE task=?', [id])
      try {
        if (!rs.goToNextRow()) return { promptTokens: promptTokens, completionTokens: completionTokens, calls: 1 }
        return { promptTokens: rs.getLong(0), completionTokens: rs.getLong(1), calls: rs.getLong(2) }
      } finally { rs.close() }
    })
  }

  async loadUsage(id: number): Promise<TaskUsage> {
    this.checkTaskId(id)
    const rs = await this.store.querySql('SELECT prompt_tokens,completion_tokens,calls FROM task_usage WHERE task=?', [id])
    try {
      if (!rs.goToNextRow()) return { promptTokens: 0, completionTokens: 0, calls: 0 }
      return { promptTokens: rs.getLong(0), completionTokens: rs.getLong(1), calls: rs.getLong(2) }
    } finally { rs.close() }
  }

  async clearTasks(): Promise<void> {
    this.store.beginTransaction()
    try {
      await this.store.executeSql('DELETE FROM reply_versions')
      await this.store.executeSql('DELETE FROM entries')
      await this.store.executeSql('DELETE FROM task_pins')
      await this.store.executeSql('DELETE FROM task_usage')
      await this.store.executeSql('DELETE FROM tasks')
      this.store.commit()
    } catch (_) {
      this.store.rollBack()
      throw new Error('无法清除历史记录')
    }
  }
}


