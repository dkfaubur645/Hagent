import { createServer } from 'node:http'
import { setTimeout as delay } from 'node:timers/promises'

const MODELS = ['qwen2.5:7b', 'llama3.1:8b']
const TOOLS = { todo: 'add_todos', calendar: 'create_calendar_event', xlsx: 'create_xlsx' }
const PROBE = 'hagent_probe'
const MAX_REQUEST = 2 * 1024 * 1024
const MODE = process.argv.slice(2).find(arg => arg.startsWith('--first='))?.slice(8)
if (MODE && !['todo', 'calendar', 'xlsx', 'chat'].includes(MODE)) {
  console.error('启动失败。--first 可选 todo、calendar、xlsx 或 chat。')
  process.exit(1)
}

const EXAMPLE = [
  '可以先用下面的结构整理本周工作。\n\n',
  '| 事项 | 下一步 |\n| --- | --- |\n| 梳理需求 | 记录未决问题 |\n| 准备周会 | 汇总近期进展 |\n\n',
  '1. 先写清目标。\n2. 为每项安排负责人和截止时间。\n\n',
  '可用简短的 Markdown 记录进度。\n\n' + '\x60\x60\x60text\n待办：确认周会时间\n\x60\x60\x60'
]
let firstAvailable = Boolean(MODE)
let sequence = 0

function respondJson(response, status, data) {
  response.writeHead(status, { 'content-type': 'application/json; charset=utf-8' })
  response.end(JSON.stringify(data))
}

async function bodyOf(request) {
  const buffers = []
  let length = 0
  for await (const buffer of request) {
    length += buffer.length
    if (length > MAX_REQUEST) throw new Error('request too large')
    buffers.push(buffer)
  }
  return JSON.parse(Buffer.concat(buffers).toString('utf8'))
}

async function stream(response, id, model, deltas, finish) {
  response.writeHead(200, { 'content-type': 'text/event-stream; charset=utf-8', 'cache-control': 'no-cache' })
  response.flushHeaders()
  const created = Math.floor(Date.now() / 1000)
  const write = (delta, finishReason) => {
    const chunk = { id, object: 'chat.completion.chunk', model, created,
      choices: [{ index: 0, delta, finish_reason: finishReason }] }
    response.write('data: ' + JSON.stringify(chunk) + '\n\n')
  }
  write({ role: 'assistant' }, null)
  for (const delta of deltas) {
    await delay(28)
    if (response.destroyed) return false
    write(delta, null)
  }
  write({}, finish)
  response.end('data: [DONE]\n\n')
  return true
}

function toolDeltas(id, name, input) {
  const serialized = JSON.stringify(input)
  // Split on a character boundary so each JSON frame carries valid Unicode.
  const chars = Array.from(serialized)
  const middle = Math.ceil(chars.length / 2)
  return [
    { tool_calls: [{ index: 0, id: 'call_' + id, type: 'function',
      function: { name, arguments: chars.slice(0, middle).join('') } }] },
    { tool_calls: [{ index: 0, function: { arguments: chars.slice(middle).join('') } }] }
  ]
}

function scenario(prompt) {
  if (/excel|xlsx|表格|[生成导]出文件|生成.*文件/i.test(prompt)) return 'xlsx'
  if (/待办|清单/.test(prompt)) return 'todo'
  if (/日程|日历|会议时间|开会时间|安排.{0,8}(会议|会面)/.test(prompt)) return 'calendar'
  return 'chat'
}

function localDayTomorrow() {
  const day = new Date()
  day.setDate(day.getDate() + 1)
  const pad = number => number.toString().padStart(2, '0')
  return day.getFullYear() + '-' + pad(day.getMonth() + 1) + '-' + pad(day.getDate())
}

function argumentsFor(mode, prompt) {
  if (mode === 'todo') {
    const afterColon = prompt.split(/[：:]/, 2)[1]
    const candidates = afterColon?.split(/[、，,；;\r\n]+/).map(item => item.trim())
      .filter(item => item && Array.from(item).length <= 200)
    const items = candidates?.length ? candidates.slice(0, 30) : ['确认周会时间', '整理本周需要提交的材料']
    return { items }
  }
  if (mode === 'calendar') {
    const times = prompt.match(/\b\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}\b/g) ?? []
    const day = localDayTomorrow()
    const start = times.length > 1 ? times[0] : day + ' 10:00'
    const end = times.length > 1 ? times[1] : day + ' 10:30'
    return { title: '项目同步会（本地示例）', start, end, notes: '请核对日期、时间和标题后再保存。' }
  }
  return { path: '本周计划示例.xlsx', sheetName: '本周计划',
    rows: [['事项', '负责人', '截止时间', '状态'], ['确认需求', '项目组', '周一', '待开始'],
      ['整理材料', '项目组', '周三', '待开始'], ['交付复盘', '项目组', '周五', '待开始']] }
}

function toolResult(messages) {
  const latest = messages.at(-1)
  const value = typeof latest.content === 'string' ? latest.content : ''
  const previous = messages.slice(0, -1).findLast(message => message.role === 'assistant' &&
    message.tool_calls?.some(call => call.id === latest.tool_call_id))
  const name = previous?.tool_calls.find(call => call.id === latest.tool_call_id)?.function?.name
  if (/用户已拒绝/.test(value)) return [name, 'denied', '已按你的选择取消，这次没有执行。']
  if (/用户取消了系统日历编辑/.test(value)) return [name, 'cancelled', '你已退出系统日历编辑，这次没有保存日程。']
  if (name === TOOLS.calendar && /系统日历已确认保存日程/.test(value)) {
    return [name, 'ok', '系统日历已保存日程，你可以在日历中查看。']
  }
  if (name === TOOLS.todo) {
    const added = /已添加 (\d+) 条本机待办/.exec(value)
    if (added) return [name, 'ok', '已添加 ' + added[1] + ' 条待办，可在「我的待办」查看。']
    if (/本次新增 0 条/.test(value)) return [name, 'ok', '这些事项已在清单中，本次没有新增。']
  }
  if (name === TOOLS.xlsx && /已保存 本周计划示例\.xlsx/.test(value)) {
    return [name, 'ok', '已生成「本周计划示例.xlsx」，可在会话文件中预览或另存。']
  }
  const reply = name === TOOLS.calendar
    ? '无法确认日程是否保存，请在系统日历中核对。'
    : '这次操作没有完成，可以检查存储空间和权限后重试。'
  return [name, 'failed', reply]
}

async function handle(request, response, number) {
  const url = new URL(request.url, 'http://127.0.0.1')
  if (request.method === 'GET' && url.pathname === '/v1/models') {
    respondJson(response, 200, { object: 'list', data: MODELS.map(id => ({ id, object: 'model', owned_by: 'hagent-local-demo' })) })
    return 'models ok'
  }
  if (request.method !== 'POST' || url.pathname !== '/v1/chat/completions') {
    respondJson(response, 404, { error: { message: 'Route not found' } })
    return 'route failed'
  }
  const body = await bodyOf(request)
  if (!body || !MODELS.includes(body.model) || !Array.isArray(body.messages) ||
    !body.messages.length || body.messages.some(message => !message || typeof message.role !== 'string')) {
    respondJson(response, 400, { error: { message: 'Expected a listed model and messages' } })
    return 'chat failed'
  }
  const tools = new Set(Array.isArray(body.tools) ? body.tools.map(tool => tool?.function?.name) : [])
  const toolState = tools.size ? 'tools=on' : 'tools=off'
  const id = 'chatcmpl-local-' + number.toString()
  const latest = body.messages.at(-1)
  const prompt = typeof latest.content === 'string' ? latest.content : ''
  if (latest.role === 'tool') {
    const [name, state, reply] = toolResult(body.messages)
    const safeName = Object.values(TOOLS).includes(name) ? name : 'unknown'
    const done = await stream(response, id, body.model, [{ content: reply }], 'stop')
    return toolState + ' ' + safeName + ' ' + (done ? state : 'interrupted')
  }
  if (tools.has(PROBE)) {
    const done = await stream(response, id, body.model, toolDeltas(id, PROBE, { value: 'ok' }), 'tool_calls')
    return toolState + ' probe ' + (done ? 'ok' : 'interrupted')
  }
  if (body.messages.length === 1 && prompt === 'Reply only: OK') {
    const done = await stream(response, id, body.model, [{ content: 'OK' }], 'stop')
    return toolState + ' text-probe ' + (done ? 'ok' : 'interrupted')
  }
  const mode = firstAvailable ? MODE : scenario(prompt)
  firstAvailable = false
  const name = TOOLS[mode]
  if (name && tools.has(name)) {
    const done = await stream(response, id, body.model, toolDeltas(id, name, argumentsFor(mode, prompt)), 'tool_calls')
    return toolState + ' ' + name + ' ' + (done ? 'offered' : 'interrupted')
  }
  const text = name ? ['当前没有可调用的工具。我可以先把操作整理成可复制的草稿。\n\n', ...EXAMPLE] : EXAMPLE
  const done = await stream(response, id, body.model, text.map(content => ({ content })), 'stop')
  return toolState + ' chat ' + (done ? 'ok' : 'interrupted')
}

const server = createServer({ requestTimeout: 20000, headersTimeout: 10000 }, async (request, response) => {
  const number = ++sequence
  let result = 'request failed'
  try {
    result = await handle(request, response, number)
  } catch {
    if (!response.headersSent && !response.destroyed) {
      respondJson(response, 400, { error: { message: 'Invalid request' } })
    } else {
      response.destroy()
    }
  }
  console.log('#' + number.toString() + ' ' + result)
})
server.on('error', () => {
  console.error('本地模拟服务启动失败。')
  process.exitCode = 1
})
server.listen(15463, '127.0.0.1', () => {
  console.log('本地模拟服务已启动，1 小时后关闭。')
  setTimeout(() => {
    server.close()
    server.closeAllConnections()
  }, 60 * 60 * 1000).unref()
})

