import type { CancelToken, Tool } from '../core/Agent'

export interface TodoSnapshot {
  id: number
  text: string
  done: boolean
  due?: number
}

interface MobileArgs {
  items?: string[]
  ids?: number[]
  id?: number
  done?: boolean
  due?: string
  title?: string
  start?: string
  end?: string
  notes?: string
}

interface TodoDueInput {
  id: number
  due: number
  dueLabel: string
}

interface CalendarInput {
  title: string
  start: number
  end: number
  notes: string
  startLabel: string
  endLabel: string
}

const TODO = 'add_todos'
const LIST_TODOS = 'list_todos'
const COMPLETE_TODOS = 'complete_todos'
const SET_TODO_DUE = 'set_todo_due'
const CALENDAR = 'create_calendar_event'
const INLINE_CONTROLS = /[\x00-\x1f\x7f-\x9f\u2028\u2029\u202a-\u202e\u2066-\u2069]/

function parse(raw: string, permitted: string[]): MobileArgs {
  let args: MobileArgs
  try { args = JSON.parse(raw) as MobileArgs } catch (_) { throw new Error('请使用有效的 JSON 参数。') }
  if (!args || typeof args !== 'object' || Array.isArray(args) ||
    Object.keys(args).some((key: string): boolean => !permitted.includes(key))) {
    throw new Error('请检查工具参数名称。')
  }
  return args
}

function todoInput(raw: string): string[] {
  const items = parse(raw, ['items']).items
  if (!Array.isArray(items) || items.length < 1 || items.length > 30) throw new Error('请提供 1–30 条待办。')
  const unique = new Set<string>()
  for (const item of items) {
    if (typeof item !== 'string' || INLINE_CONTROLS.test(item)) throw new Error('待办应为单行文本且不能包含控制字符。')
    const text = item.trim()
    if (!text || Array.from(text).length > 200) throw new Error('每条待办应有 1–200 个字符。')
    unique.add(text)
  }
  return Array.from(unique)
}

function localTime(value: string | undefined): number {
  const match = typeof value === 'string' ? /^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})$/.exec(value) : null
  if (!match || value?.length !== 16) throw new Error('请使用本地时间 YYYY-MM-DD HH:mm。')
  const year = Number(match[1])
  const month = Number(match[2])
  const day = Number(match[3])
  const hour = Number(match[4])
  const minute = Number(match[5])
  const date = new Date(2000, 0, 1, hour, minute)
  date.setFullYear(year, month - 1, day)
  if (date.getFullYear() !== year || date.getMonth() + 1 !== month || date.getDate() !== day ||
    date.getHours() !== hour || date.getMinutes() !== minute) {
    throw new Error('请核对日期和时间，确保该时间在设备时区内有效。')
  }
  return date.getTime()
}

function calendarInput(raw: string): CalendarInput {
  const args = parse(raw, ['title', 'start', 'end', 'notes'])
  const title = typeof args.title === 'string' ? args.title.trim() : ''
  if (!title || !args.title || INLINE_CONTROLS.test(args.title) || title.length > 200) {
    throw new Error('请填写 1–200 字且没有控制字符的单行日程标题。')
  }
  const notes = args.notes === undefined ? '' : args.notes
  if (typeof notes !== 'string' || notes.length > 1000 || INLINE_CONTROLS.test(notes.replace(/\r?\n/g, ''))) {
    throw new Error('请将备注缩短至 1000 字以内并移除控制字符。')
  }
  const start = localTime(args.start)
  const end = localTime(args.end)
  if (end <= start) throw new Error('结束时间必须晚于开始时间。')
  return { title: title, start: start, end: end, notes: notes,
    startLabel: (args.start ?? '').replace('T', ' '), endLabel: (args.end ?? '').replace('T', ' ') }
}

function completeTodoInput(raw: string): { ids: number[]; done: boolean } {
  const args = parse(raw, ['ids', 'done'])
  if (!Array.isArray(args.ids) || args.ids.length < 1 || args.ids.length > 30) {
    throw new Error('请提供 1–30 个有效的待办编号。')
  }
  const done = args.done === undefined ? true : args.done
  if (typeof done !== 'boolean') throw new Error('待办完成状态必须是布尔值。')
  const unique = new Set<number>()
  for (const id of args.ids) {
    if (typeof id !== 'number' || !Number.isSafeInteger(id) || id <= 0) {
      throw new Error('待办编号必须是正整数。')
    }
    unique.add(id)
  }
  return { ids: Array.from(unique), done: done }
}

function formatLocalMinute(timestamp: number): string {
  const date = new Date(timestamp)
  const pad = (value: number): string => value < 10 ? '0' + value.toString() : value.toString()
  return date.getFullYear().toString() + '-' + pad(date.getMonth() + 1) + '-' + pad(date.getDate()) +
    ' ' + pad(date.getHours()) + ':' + pad(date.getMinutes())
}

function setTodoDueInput(raw: string): TodoDueInput {
  const args = parse(raw, ['id', 'due'])
  if (typeof args.id !== 'number' || !Number.isSafeInteger(args.id) || args.id <= 0) {
    throw new Error('待办编号必须是正整数。')
  }
  const due = localTime(args.due)
  return { id: args.id, due: due, dueLabel: (args.due ?? '').replace('T', ' ') }
}

function validation(name: string, raw: string): string {
  try {
    if (name === TODO) todoInput(raw)
    else if (name === COMPLETE_TODOS) completeTodoInput(raw)
    else if (name === SET_TODO_DUE) setTodoDueInput(raw)
    else calendarInput(raw)
    return ''
  } catch (error) {
    return (error as Error).message
  }
}

export function mobilePreview(name: string, args: string): string {
  if (name !== TODO && name !== CALENDAR && name !== COMPLETE_TODOS && name !== SET_TODO_DUE) return ''
  try {
    if (name === TODO) return todoInput(args).map((item: string): string => '• ' + item).join('\n')
    if (name === COMPLETE_TODOS) {
      const parsed = completeTodoInput(args)
      return (parsed.done ? '标记为已完成' : '重新标记为未完成') + '：编号 ' + parsed.ids.map((id: number) => '#' + id.toString()).join('、')
    }
    if (name === SET_TODO_DUE) {
      const parsed = setTodoDueInput(args)
      return '待办编号：#' + parsed.id.toString() + '\n提醒/截止时间（本地）：' + parsed.dueLabel
    }
    const event = calendarInput(args)
    return '标题：' + event.title + '\n开始（本地时间）：' + event.startLabel +
      '\n结束（本地时间）：' + event.endLabel + '\n备注：' + (event.notes || '无')
  } catch (error) {
    return '参数无效，本次不会执行。' + (error as Error).message
  }
}

export function mobileTools(add: (items: string[]) => Promise<number>,
  calendar: (title: string, start: number, end: number, notes: string) => Promise<boolean>,
  list?: () => Promise<TodoSnapshot[]>,
  complete?: (ids: number[], done: boolean) => Promise<number>,
  setDue?: (id: number, due: number) => Promise<boolean>): Tool[] {
  const tools: Tool[] = [
    {
      name: TODO, description: '把 1–30 条具体行动加入本机待办，需用户确认，每条最多 200 字。',
      parameters: '{"type":"object","properties":{"items":{"type":"array","minItems":1,"maxItems":30,"items":{"type":"string","minLength":1,"maxLength":200}}},"required":["items"],"additionalProperties":false}',
      risk: 'write', validate: (args: string): string => validation(TODO, args),
      run: async (args: string, signal: CancelToken): Promise<string> => {
        const items = todoInput(args)
        signal.check()
        const count = await add(items)
        return count > 0 ? '已添加 ' + count + ' 条本机待办。' : '这些事项已在清单中，本次新增 0 条。'
      }
    },
    {
      name: CALENDAR, description: '打开系统日历编辑页，由用户决定是否保存。起止用设备本地时间 YYYY-MM-DD HH:mm。',
      parameters: '{"type":"object","properties":{"title":{"type":"string","minLength":1,"maxLength":200},"start":{"type":"string"},"end":{"type":"string"},"notes":{"type":"string","maxLength":1000}},"required":["title","start","end"],"additionalProperties":false}',
      risk: 'external', waitForUser: true, validate: (args: string): string => validation(CALENDAR, args),
      run: async (args: string, signal: CancelToken): Promise<string> => {
        const event = calendarInput(args)
        signal.check()
        const saved = await calendar(event.title, event.start, event.end, event.notes)
        return saved ? '系统日历已确认保存日程。' : '用户取消了系统日历编辑，本次未保存日程。'
      }
    }
  ]
  if (list) {
    tools.push({
      name: LIST_TODOS, description: '读取本机待办清单的编号、完成状态与内容。',
      parameters: '{"type":"object","properties":{},"additionalProperties":false}',
      risk: 'read',
      run: async (_args: string, signal: CancelToken): Promise<string> => {
        signal.check()
        const items = await list()
        if (!items.length) return '当前本机待办清单为空。'
        return items.slice(0, 100).map((item: TodoSnapshot): string =>
          '#' + item.id.toString() + ' [' + (item.done ? '已完成' : '待完成') + '] ' + item.text +
          (item.due && item.due > 0 ? '（截止：' + formatLocalMinute(item.due) + '）' : '')).join('\n')
      }
    })
  }
  if (complete) {
    tools.push({
      name: COMPLETE_TODOS, description: '按待办编号批量更新完成状态，需先通过 list_todos 确认编号并征得用户同意。',
      parameters: '{"type":"object","properties":{"ids":{"type":"array","minItems":1,"maxItems":30,"items":{"type":"integer","minimum":1}},"done":{"type":"boolean"}},"required":["ids"],"additionalProperties":false}',
      risk: 'write', validate: (args: string): string => validation(COMPLETE_TODOS, args),
      run: async (args: string, signal: CancelToken): Promise<string> => {
        const parsed = completeTodoInput(args)
        signal.check()
        const updated = await complete(parsed.ids, parsed.done)
        return '已更新 ' + updated.toString() + ' 条本机待办状态。'
      }
    })
  }
  if (setDue) {
    tools.push({
      name: SET_TODO_DUE, description: '设置指定待办的本地提醒/截止时间，格式 YYYY-MM-DD HH:mm，需用户确认。',
      parameters: '{"type":"object","properties":{"id":{"type":"integer","minimum":1},"due":{"type":"string"}},"required":["id","due"],"additionalProperties":false}',
      risk: 'write', validate: (args: string): string => validation(SET_TODO_DUE, args),
      run: async (args: string, signal: CancelToken): Promise<string> => {
        const parsed = setTodoDueInput(args)
        signal.check()
        const updated = await setDue(parsed.id, parsed.due)
        return updated
          ? '已将待办 #' + parsed.id.toString() + ' 的提醒/截止时间设置为 ' + parsed.dueLabel + '。'
          : '未找到待办 #' + parsed.id.toString() + '，未更新截止时间。'
      }
    })
  }
  return tools
}
