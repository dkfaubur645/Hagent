export interface TodoDraft {
  items: string[]
  error: string
}

export interface ChecklistLine {
  text: string
  done: boolean
}

export interface IntakeDraft {
  text: string
  error: string
}

const TODO_BATCH_LIMIT = 30
const TODO_LENGTH_LIMIT = 200
const TODO_CONTROL = /[\x00-\x1f\x7f-\x9f\u2028\u2029\u202a-\u202e\u2066-\u2069]/
const TODO_MARKER = /^(?:(?:[-*+•]|[0-9]{1,3}[.)、．）])(?:\s+|$))?(?:\[[ xX]\](?:\s+|$))?/
const SHARE_LENGTH_LIMIT = 40000
const CHECKLIST_HEADING = '我的待办\n\n'

export function parseTodoDraft(raw: string): TodoDraft {
  const items = new Set<string>()
  const lines = raw.split(/\r\n|[\r\n]/)
  for (let index = 0; index < lines.length; index++) {
    const line = lines[index].trim()
    if (!line) continue
    const text = line.replace(TODO_MARKER, '').trim()
    if (!text) continue
    if (TODO_CONTROL.test(text)) return { items: [], error: '第 ' + (index + 1).toString() + ' 行含有不可用字符。' }
    if (Array.from(text).length > TODO_LENGTH_LIMIT) {
      return { items: [], error: '第 ' + (index + 1).toString() + ' 行超过 200 个字符。' }
    }
    items.add(text)
    if (items.size > TODO_BATCH_LIMIT) return { items: [], error: '每次最多保存 30 项待办。' }
  }
  if (items.size === 0) return { items: [], error: '请至少填写一项待办。' }
  return { items: Array.from(items), error: '' }
}

export function checklistParts(items: ChecklistLine[]): string[] {
  const parts: string[] = []
  let part = CHECKLIST_HEADING
  for (const item of items) {
    const line = (item.done ? '已完成 · ' : '待完成 · ') + item.text
    if (part.length + line.length + 1 > SHARE_LENGTH_LIMIT) {
      parts.push(part)
      part = CHECKLIST_HEADING
    }
    if (part !== CHECKLIST_HEADING) part += '\n'
    part += line
  }
  if (part !== CHECKLIST_HEADING) parts.push(part)
  return parts
}

export function makeIntakeDraft(raw: string, intent: string, limit: number): IntakeDraft {
  if (!raw.trim()) return { text: '', error: '请保留要放入草稿的内容。' }
  let instruction = ''
  if (intent === 'summarize') instruction = '请总结以下材料，提取关键信息。'
  if (intent === 'translate') instruction = '请把以下材料翻译成中文，保留原有结构。'
  const text = instruction ? instruction + '\n\n' + raw : raw
  if (text.length > limit) return { text: '', error: '内容超过 ' + limit.toString() + ' 字，请缩短正文或改为仅插入正文。' }
  return { text: text, error: '' }
}
