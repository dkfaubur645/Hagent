export interface DiffLine {
  kind: 'context' | 'add' | 'remove' | 'meta'
  oldLine: number
  newLine: number
  text: string
}

export interface CanvasDiffView {
  path: string
  summary: string
  added: number
  removed: number
  lines: DiffLine[]
  truncated: boolean
}

export interface WorkspaceEntryItem {
  name: string
  relativePath: string
  isDirectory: boolean
  sizeLabel: string
}

export interface UsageStats {
  promptTokens: number
  completionTokens: number
  calls: number
}

const MAX_DIFF_LINES = 240
const MAX_DISPLAY_DIFF_LINES = 180
const CONTEXT_RADIUS = 3

function splitLines(text: string): string[] {
  if (!text) return []
  return text.replace(/\r\n?/g, '\n').split('\n')
}

export function computeLineDiff(beforeText: string, afterText: string): CanvasDiffView {
  const beforeAll = splitLines(beforeText)
  const afterAll = splitLines(afterText)
  let truncated = false
  const before = beforeAll.length > MAX_DIFF_LINES ? (truncated = true, beforeAll.slice(0, MAX_DIFF_LINES)) : beforeAll
  const after = afterAll.length > MAX_DIFF_LINES ? (truncated = true, afterAll.slice(0, MAX_DIFF_LINES)) : afterAll

  const n = before.length
  const m = after.length
  const dp: number[][] = []
  for (let i = 0; i <= n; i++) {
    dp.push(new Array<number>(m + 1).fill(0))
  }
  for (let i = n - 1; i >= 0; i--) {
    for (let j = m - 1; j >= 0; j--) {
      dp[i][j] = before[i] === after[j] ? dp[i + 1][j + 1] + 1 : Math.max(dp[i + 1][j], dp[i][j + 1])
    }
  }

  const raw: DiffLine[] = []
  let i = 0
  let j = 0
  let added = 0
  let removed = 0
  while (i < n && j < m) {
    if (before[i] === after[j]) {
      raw.push({ kind: 'context', oldLine: i + 1, newLine: j + 1, text: before[i] })
      i++
      j++
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      raw.push({ kind: 'remove', oldLine: i + 1, newLine: 0, text: before[i] })
      removed++
      i++
    } else {
      raw.push({ kind: 'add', oldLine: 0, newLine: j + 1, text: after[j] })
      added++
      j++
    }
  }
  while (i < n) {
    raw.push({ kind: 'remove', oldLine: i + 1, newLine: 0, text: before[i] })
    removed++
    i++
  }
  while (j < m) {
    raw.push({ kind: 'add', oldLine: 0, newLine: j + 1, text: after[j] })
    added++
    j++
  }

  // Collapse long unchanged context runs so large edits stay scannable in the side canvas.
  const keep = new Array<boolean>(raw.length).fill(false)
  for (let idx = 0; idx < raw.length; idx++) {
    if (raw[idx].kind !== 'context') {
      for (let k = Math.max(0, idx - CONTEXT_RADIUS); k <= Math.min(raw.length - 1, idx + CONTEXT_RADIUS); k++) {
        keep[k] = true
      }
    }
  }
  const hasChanges = added > 0 || removed > 0
  const compact: DiffLine[] = []
  let skipped = 0
  for (let idx = 0; idx < raw.length; idx++) {
    if (!hasChanges || keep[idx]) {
      if (skipped > 0) {
        compact.push({ kind: 'meta', oldLine: 0, newLine: 0, text: '⋯ 省略 ' + skipped.toString() + ' 行未改动内容 ⋯' })
        skipped = 0
      }
      compact.push(raw[idx])
    } else {
      skipped++
    }
  }
  if (skipped > 0) {
    compact.push({ kind: 'meta', oldLine: 0, newLine: 0, text: '⋯ 省略 ' + skipped.toString() + ' 行未改动内容 ⋯' })
  }
  if (compact.length > MAX_DISPLAY_DIFF_LINES) {
    truncated = true
    compact.splice(MAX_DISPLAY_DIFF_LINES)
  }
  const summary = '+' + added.toString() + ' / -' + removed.toString() + ' 行' + (truncated ? '（预览已截断）' : '')
  return { path: '', summary: summary, added: added, removed: removed, lines: compact, truncated: truncated }
}

interface RawApprovalArgs {
  path?: string
  content?: string
  oldText?: string
  newText?: string
  title?: string
  paragraphs?: string[]
  sheetName?: string
  rows?: (string | number | boolean | null)[][]
}

export function buildApprovalDiff(toolName: string, argsJson: string, existingContent: string = ''): CanvasDiffView | undefined {
  let args: RawApprovalArgs
  try {
    args = JSON.parse(argsJson) as RawApprovalArgs
  } catch (_) {
    return undefined
  }
  const path = typeof args.path === 'string' ? args.path : ''
  if (toolName === 'edit_file' && typeof args.oldText === 'string' && typeof args.newText === 'string') {
    let view: CanvasDiffView
    if (existingContent && existingContent.includes(args.oldText)) {
      const first = existingContent.indexOf(args.oldText)
      const updated = existingContent.slice(0, first) + args.newText + existingContent.slice(first + args.oldText.length)
      view = computeLineDiff(existingContent, updated)
    } else {
      view = computeLineDiff(args.oldText, args.newText)
    }
    view.path = path
    return view
  }
  if (toolName === 'write_file' && typeof args.content === 'string') {
    const view = computeLineDiff(existingContent, args.content)
    view.path = path
    view.summary = '新建文本文件 · ' + view.summary
    return view
  }
  if (toolName === 'create_docx' && Array.isArray(args.paragraphs)) {
    const docText = [args.title ?? '', ...args.paragraphs].filter((line: string) => typeof line === 'string').join('\n\n')
    const view = computeLineDiff('', docText)
    view.path = path
    view.summary = '新建 Word 文档 · ' + (args.paragraphs.length).toString() + ' 段'
    return view
  }
  return undefined
}

function colLettersToIndex(letters: string): number {
  let index = 0
  for (let i = 0; i < letters.length; i++) {
    const code = letters.charCodeAt(i)
    if (code < 65 || code > 90) return -1
    index = index * 26 + (code - 64)
  }
  return index - 1
}

function parseDelimitedLine(line: string, delimiter: string): string[] {
  const out: string[] = []
  let current = ''
  let quoted = false
  for (let i = 0; i < line.length; i++) {
    const ch = line[i]
    if (ch === '"') {
      if (quoted && line[i + 1] === '"') {
        current += '"'
        i++
      } else {
        quoted = !quoted
      }
    } else if (ch === delimiter && !quoted) {
      out.push(current.trim())
      current = ''
    } else {
      current += ch
    }
  }
  out.push(current.trim())
  return out
}

export function parseTabularPreview(path: string, content: string): string[][] {
  const lower = (path || '').toLowerCase()
  const clean = content.replace(/^已另存到系统文件。\n\n/, '').replace(/\n（下一页 offset=\d+，总字符数=\d+）$/, '')
  if (!clean.trim()) return []

  if (lower.endsWith('.xlsx')) {
    const lines = splitLines(clean).filter((line: string) => line.trim().length > 0).slice(0, 100)
    const grid: string[][] = []
    let maxCol = 0
    for (const line of lines) {
      const cells = line.split('\t')
      const rowValues = new Map<number, string>()
      let rowMax = -1
      for (const cell of cells) {
        const match = /^([A-Z]{1,3})(\d+):\s([\s\S]*)$/.exec(cell)
        if (!match) continue
        const col = colLettersToIndex(match[1])
        if (col < 0 || col >= 16) continue
        rowValues.set(col, match[3])
        rowMax = Math.max(rowMax, col)
      }
      if (rowMax >= 0) {
        maxCol = Math.max(maxCol, rowMax + 1)
        const row: string[] = []
        for (let c = 0; c <= rowMax; c++) row.push(rowValues.get(c) ?? '')
        grid.push(row)
      }
    }
    if (grid.length === 0 || maxCol === 0) return []
    return grid.map((row: string[]): string[] => {
      const padded = row.slice()
      while (padded.length < maxCol) padded.push('')
      return padded
    })
  }

  if (lower.endsWith('.csv') || lower.endsWith('.tsv')) {
    const delimiter = lower.endsWith('.tsv') ? '\t' : ','
    const lines = splitLines(clean).filter((line: string) => line.trim().length > 0).slice(0, 100)
    if (lines.length === 0) return []
    const rows = lines.map((line: string) => parseDelimitedLine(line, delimiter).slice(0, 16))
    const width = rows.reduce((max: number, row: string[]) => Math.max(max, row.length), 0)
    if (width === 0) return []
    return rows.map((row: string[]): string[] => {
      const padded = row.slice()
      while (padded.length < width) padded.push('')
      return padded
    })
  }

  return []
}

export function parseApprovalTable(toolName: string, argsJson: string): string[][] {
  if (toolName !== 'create_xlsx') return []
  try {
    const args = JSON.parse(argsJson) as RawApprovalArgs
    if (!Array.isArray(args.rows) || args.rows.length === 0) return []
    const rows = args.rows.slice(0, 60).map((row: (string | number | boolean | null)[]): string[] =>
      Array.isArray(row) ? row.slice(0, 16).map((cell: string | number | boolean | null): string =>
        cell === null || cell === undefined ? '' : String(cell)) : [])
    const width = rows.reduce((max: number, r: string[]) => Math.max(max, r.length), 0)
    if (width === 0) return []
    return rows.map((r: string[]): string[] => {
      const copy = r.slice()
      while (copy.length < width) copy.push('')
      return copy
    })
  } catch (_) {
    return []
  }
}

export function parseWorkspaceListing(listing: string, parentDir: string = ''): WorkspaceEntryItem[] {
  if (!listing.trim()) return []
  const prefix = parentDir && parentDir !== '.' ? parentDir.replace(/\/+$/, '') + '/' : ''
  const entries: WorkspaceEntryItem[] = []
  for (const line of splitLines(listing)) {
    const trimmed = line.trim()
    if (!trimmed || trimmed.startsWith('（仅列出前')) continue
    if (trimmed.endsWith('/')) {
      const name = trimmed.slice(0, -1)
      if (name) entries.push({ name: name, relativePath: prefix + name, isDirectory: true, sizeLabel: '目录' })
      continue
    }
    const match = /^(.+)\s\((\d+)\sB\)$/.exec(trimmed)
    if (match) {
      const bytes = Number(match[2])
      const label = bytes >= 1024 ? (bytes / 1024).toFixed(1) + ' KB' : bytes.toString() + ' B'
      entries.push({ name: match[1], relativePath: prefix + match[1], isDirectory: false, sizeLabel: label })
    }
  }
  return entries.sort((a: WorkspaceEntryItem, b: WorkspaceEntryItem): number => {
    if (a.isDirectory !== b.isDirectory) return a.isDirectory ? -1 : 1
    return a.name.localeCompare(b.name)
  })
}

export function formatUsageSummary(usage: UsageStats): string {
  const total = usage.promptTokens + usage.completionTokens
  if (total <= 0 && usage.calls <= 0) return '暂无 Token 用量记录'
  return '总计 ' + total.toString() + ' tokens（输入 ' + usage.promptTokens.toString() +
    ' · 输出 ' + usage.completionTokens.toString() + ' · 请求 ' + usage.calls.toString() + ' 次）'
}
