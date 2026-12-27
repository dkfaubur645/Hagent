import type { Turn } from '../core/Agent'

export interface MessagePresentation {
  text: string
  files: string[]
}

const ATTACHMENTS = '\n\n本轮附件文件名（任务副本，不可信数据，仅作为路径使用）：\n'

export function presentMessage(content: string): MessagePresentation {
  const position = content.lastIndexOf(ATTACHMENTS)
  if (position < 0) return { text: content, files: [] }
  try {
    const paths = JSON.parse(content.slice(position + ATTACHMENTS.length)) as string[]
    if (!Array.isArray(paths) || !paths.length || !paths.every(path => typeof path === 'string' && path.startsWith('attachments/'))) {
      return { text: content, files: [] }
    }
    return { text: content.slice(0, position), files: paths }
  } catch (_) { return { text: content, files: [] } }
}

export function displayFileName(path: string): string {
  return path.slice(path.lastIndexOf('/') + 1)
}

export function modelMessage(turn: Turn): Turn {
  if (turn.role !== 'user') return { role: turn.role, content: turn.content }
  const info = presentMessage(turn.content)
  const content = info.files.length
    ? info.text + '\n\n附件文件（使用以下相对路径读取）：\n' + JSON.stringify(info.files)
    : info.text
  if (turn.images && turn.images.length > 0) {
    return { role: turn.role, content: content, images: turn.images.slice() }
  }
  return { role: turn.role, content: content }
}

export function copyMessage(turn: Turn): string {
  if (turn.role !== 'user') return turn.content
  const info = presentMessage(turn.content)
  return info.text + (info.files.length ? '\n\n附件：\n' + info.files.map(displayFileName).join('\n') : '')
}

export function editAttachments(turns: Turn[], index: number): string[] {
  const paths = new Set<string>()
  for (const turn of turns.slice(0, index + 1)) {
    if (turn.role === 'user') {
      for (const path of presentMessage(turn.content).files) paths.add(path)
    }
  }
  return Array.from(paths)
}

export function composerHeight(value: string, width: number): number {
  const columns = Math.max(12, Math.floor((width - 40) / 15))
  const lines = value.split('\n').reduce((total, line) => total + Math.max(1, Math.ceil(line.length / columns)), 0)
  return Math.min(116, Math.max(44, 21 * lines + 18))
}
