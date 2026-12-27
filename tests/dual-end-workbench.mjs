import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { registerHooks, stripTypeScriptTypes } from 'node:module'
import { DatabaseSync } from 'node:sqlite'
import test from 'node:test'
import { Agent, CancelToken, inspectProbe } from '../entry/src/main/ets/core/Agent.ts'
import {
  buildApprovalDiff,
  computeLineDiff,
  formatUsageSummary,
  parseApprovalTable,
  parseTabularPreview,
  parseWorkspaceListing
} from '../entry/src/main/ets/platform/CanvasModel.ts'
import {
  CANVAS_BREAKPOINT_VP,
  normalizeFormFactor,
  resolveDeviceCapabilities,
  templatesForDevice
} from '../entry/src/main/ets/platform/DeviceProfile.ts'
import { presentMessage, editAttachments, modelMessage } from '../entry/src/main/ets/components/ChatPresentation.ts'
import { mobilePrompt } from '../entry/src/main/ets/platform/Navigation.ts'
import { historyPlatform } from './support/history-rdb.mjs'

registerHooks({
  resolve(name, context, next) {
    if (name === '../core/Agent') return next('../core/Agent.ts', context)
    if (name === './Safety') return next('./Safety.ts', context)
    return next(name, context)
  }
})
const { mobileTools, mobilePreview } = await import('../entry/src/main/ets/platform/MobileTools.ts')
const office = await import('../entry/src/main/ets/files/Office.ts')

function sseStream(parts, usage) {
  const frames = parts.map(part => 'data: ' + JSON.stringify({ choices: [{ index: 0, ...part }] }) + '\r\n\r\n')
  if (usage) frames.push('data: ' + JSON.stringify({ choices: [], usage }) + '\r\n\r\n')
  return frames.join('') + 'data: [DONE]\r\n\r\n'
}

test('three-end device profile separates phone sandbox, tablet hybrid dual-mode, and 2in1 desktop canvas', () => {
  assert.equal(normalizeFormFactor('phone'), 'phone')
  assert.equal(normalizeFormFactor('tablet'), 'tablet')
  assert.equal(normalizeFormFactor('2in1'), '2in1')
  assert.equal(normalizeFormFactor('pc'), '2in1')

  const phone = resolveDeviceCapabilities('phone', 390, 'mobile:1')
  assert.equal(phone.usesSessionSandbox, true)
  assert.equal(phone.supportsDirectoryWorkspace, false)
  assert.equal(phone.supportsSplitCanvas, false)
  assert.equal(phone.supportsOcrCapture, true)

  const tabletSandbox = resolveDeviceCapabilities('tablet', 1100, '')
  assert.equal(tabletSandbox.usesSessionSandbox, true)
  assert.equal(tabletSandbox.supportsAttachments, true)
  assert.equal(tabletSandbox.supportsDirectoryWorkspace, true)
  assert.equal(tabletSandbox.supportsSplitCanvas, true)
  assert.equal(tabletSandbox.supportsOcrCapture, true)

  const tabletMounted = resolveDeviceCapabilities('tablet', 1100, 'file:///storage/project')
  assert.equal(tabletMounted.usesSessionSandbox, false)
  assert.equal(tabletMounted.supportsAttachments, false)
  assert.equal(tabletMounted.supportsSplitCanvas, true)

  const desktop = resolveDeviceCapabilities('2in1', CANVAS_BREAKPOINT_VP + 100, 'file:///Users/work')
  assert.equal(desktop.isDesktop, true)
  assert.equal(desktop.usesSessionSandbox, false)
  assert.equal(desktop.supportsSplitSidebar, true)
  assert.equal(desktop.supportsSplitCanvas, true)
  assert.equal(desktop.supportsKeyboardShortcuts, true)

  const phoneSkills = templatesForDevice('phone', true, false, false)
  const desktopMountedSkills = templatesForDevice('2in1', true, false, true)
  assert.ok(!phoneSkills.some(item => item.requiresDirectory))
  assert.ok(desktopMountedSkills.some(item => item.id === 'desktop-audit'))
})

test('CanvasModel computes contextual line diffs, parses Office XLSX/CSV grids, and formats workspace trees', () => {
  const original = Array.from({ length: 14 }, (_, i) => 'line-' + (i + 1)).join('\n')
  const approval = buildApprovalDiff('edit_file', JSON.stringify({
    path: 'docs/plan.md',
    oldText: 'line-7',
    newText: 'line-7-updated\nline-7b'
  }), original)
  assert.ok(approval)
  assert.equal(approval.path, 'docs/plan.md')
  assert.equal(approval.added, 2)
  assert.equal(approval.removed, 1)
  assert.ok(approval.lines.some(line => line.kind === 'meta'))
  assert.ok(approval.lines.some(line => line.kind === 'remove' && line.text === 'line-7'))
  assert.ok(approval.lines.some(line => line.kind === 'add' && line.text === 'line-7-updated'))

  const xlsxBytes = office.makeXlsx('周计划', [
    ['日期', '任务', '状态'],
    ['周一', '桌面画布重构', '已完成'],
    ['周三', '跨端回归校验', '进行中']
  ])
  const xml = new TextDecoder().decode(office.readStoredOffice(xlsxBytes, 'xl/worksheets/sheet1.xml'))
  const extracted = office.extractOfficeText(xml, false)
  const grid = parseTabularPreview('reports/周计划.xlsx', extracted)
  assert.deepEqual(grid, [
    ['日期', '任务', '状态'],
    ['周一', '桌面画布重构', '已完成'],
    ['周三', '跨端回归校验', '进行中']
  ])

  const csvGrid = parseTabularPreview('data.csv', '模块,"说明,备注"\n画布,"并排预览,Diff"')
  assert.deepEqual(csvGrid, [['模块', '说明,备注'], ['画布', '并排预览,Diff']])

  const approvalTable = parseApprovalTable('create_xlsx', JSON.stringify({
    path: 'a.xlsx', sheetName: 'S1', rows: [['指标', '数值'], ['通过率', 100]]
  }))
  assert.deepEqual(approvalTable, [['指标', '数值'], ['通过率', '100']])

  const tree = parseWorkspaceListing('notes.md (512 B)\ndocs/\nreport.xlsx (4096 B)', 'sub')
  assert.deepEqual(tree.map(e => [e.name, e.relativePath, e.isDirectory, e.sizeLabel]), [
    ['docs', 'sub/docs', true, '目录'],
    ['notes.md', 'sub/notes.md', false, '512 B'],
    ['report.xlsx', 'sub/report.xlsx', false, '4.0 KB']
  ])
  assert.match(formatUsageSummary({ promptTokens: 320, completionTokens: 180, calls: 2 }), /500 tokens.*320.*180.*2 次/)
  assert.equal(computeLineDiff('a', 'a').added, 0)
})

test('Agent batches read-only tools concurrently and allows revision notes on rejected write calls', async () => {
  let activeReads = 0
  let maxConcurrentReads = 0
  const writeAttempts = []

  const readTool = {
    name: 'read_file',
    risk: 'read',
    description: 'read',
    parameters: '{"type":"object"}',
    async run(args) {
      activeReads++
      maxConcurrentReads = Math.max(maxConcurrentReads, activeReads)
      await new Promise(resolve => setTimeout(resolve, 25))
      activeReads--
      return 'content:' + JSON.parse(args).path
    }
  }
  const writeTool = {
    name: 'write_file',
    risk: 'write',
    description: 'write',
    parameters: '{"type":"object"}',
    async run(args) {
      writeAttempts.push(JSON.parse(args))
      return 'saved'
    }
  }

  const responses = [
    sseStream([
      {
        delta: {
          reasoning_content: '先并行读取两份材料…',
          tool_calls: [
            { index: 0, id: 'r1', type: 'function', function: { name: 'read_file', arguments: '{"path":"a.md"}' } },
            { index: 1, id: 'r2', type: 'function', function: { name: 'read_file', arguments: '{"path":"b.md"}' } }
          ]
        },
        finish_reason: 'tool_calls'
      }
    ], { prompt_tokens: 100, completion_tokens: 30 }),
    sseStream([
      {
        delta: {
          tool_calls: [
            { index: 0, id: 'w1', type: 'function', function: { name: 'write_file', arguments: '{"path":"draft.md","content":"v1"}' } }
          ]
        },
        finish_reason: 'tool_calls'
      }
    ], { prompt_tokens: 140, completion_tokens: 25 }),
    sseStream([
      {
        delta: {
          tool_calls: [
            { index: 0, id: 'w2', type: 'function', function: { name: 'write_file', arguments: '{"path":"final.md","content":"v2"}' } }
          ]
        },
        finish_reason: 'tool_calls'
      }
    ], { prompt_tokens: 180, completion_tokens: 25 }),
    sseStream([{ delta: { content: '已按修改意见写入 final.md' }, finish_reason: 'stop' }],
      { prompt_tokens: 200, completion_tokens: 15 })
  ]

  const requests = []
  const events = []
  const agent = new Agent({
    async stream(body, consume) {
      requests.push(JSON.parse(body))
      consume(responses.shift())
    }
  }, [readTool, writeTool], false, '项目约定：输出文件使用简体中文标题')

  let confirmCount = 0
  const answer = await agent.run('demo', [{ role: 'user', content: '汇总材料' }], new CancelToken(),
    event => events.push(event),
    async (_name, args) => {
      confirmCount++
      if (JSON.parse(args).path === 'draft.md') {
        return { approved: false, note: '文件名请改为 <final.md> 并精简段落' }
      }
      return { approved: true }
    })

  assert.equal(answer, '已按修改意见写入 final.md')
  assert.equal(maxConcurrentReads, 2, 'consecutive read tools should execute concurrently')
  assert.equal(confirmCount, 2)
  assert.deepEqual(writeAttempts, [{ path: 'final.md', content: 'v2' }])
  assert.match(requests[0].messages[0].content, /AGENTS\.md[\s\S]*简体中文标题/)
  assert.match(requests[2].messages.at(-1).content, /用户未批准本次参数.*&lt;final\.md&gt;/)
  assert.ok(events.some(e => e.type === 'reasoning' && e.text.includes('并行读取')))
  assert.equal(events.filter(e => e.type === 'usage').length, 4)
})

test('Network extractReadableHtml strips script/style boilerplate and preserves safe error diagnostics', async () => {
  const ets = await readFile(new URL('../entry/src/main/ets/network/Network.ets', import.meta.url), 'utf8')
  const code = stripTypeScriptTypes(ets.slice(ets.indexOf('function hostname(')).replace(/export /g, ''))
  const rcp = {
    Request: class { constructor(url, method, headers, body) { Object.assign(this, { url, method, headers, body }) } },
    createSession({ requestConfiguration: config }) {
      return {
        async fetch(req) {
          const events = config.tracing.httpEventsHandler
          if (req.url.includes('rate-limit')) {
            events.onStatusCodeReceive(429)
            return { statusCode: 429 }
          }
          events.onStatusCodeReceive(200)
          const html = `<!DOCTYPE html><html><head><title>鸿蒙双端架构指南</title>
            <style>body { color: red; } ${'.noise{padding:1px;}'.repeat(400)}</style>
            <script>window.__SECRET__ = "${'x'.repeat(5000)}";</script></head>
            <body><nav>导航噪音</nav><article><h1>跨端分工设计</h1><p>手机负责随身采集，电脑负责深度画布。</p>
            <ul><li>第一项：并行读取</li><li>第二项：<a href="https://example.org/spec">规范文档</a></li></ul></article>
            <footer>页脚版权</footer></body></html>`
          events.onDataReceive(new TextEncoder().encode(html).buffer)
          return { statusCode: 200 }
        },
        cancel() {},
        close() {}
      }
    }
  }
  const util = {
    TextDecoder: {
      create() {
        const decoder = new TextDecoder()
        return { decodeToString: (arr, opts) => decoder.decode(arr, opts) }
      }
    }
  }
  const dns = { getAddressesByName: async () => [{ address: '8.8.8.8' }] }
  const { ModelTransport, webTools, extractReadableHtml } = Function('rcp', 'util', 'connection', 'inspectProbe',
    code + '\nreturn {ModelTransport,webTools,extractReadableHtml}')(rcp, util, dns, inspectProbe)

  assert.equal(extractReadableHtml('纯文本响应保持原样'), '纯文本响应保持原样')
  const cleaned = await webTools('')[0].run('{"url":"https://example.org/guide"}', new CancelToken())
  assert.match(cleaned, /网页标题：鸿蒙双端架构指南/)
  assert.match(cleaned, /# 跨端分工设计/)
  assert.match(cleaned, /• 第一项：并行读取/)
  assert.match(cleaned, /规范文档 \(https:\/\/example\.org\/spec\)/)
  assert.doesNotMatch(cleaned, /__SECRET__|导航噪音|页脚版权|\.noise/)

  // Verify 429 error surfaces safe actionable message through Agent.run without exposing raw payload
  const agent = new Agent(new ModelTransport('https://rate-limit.example.org/v1', 'secret-api-key'), [])
  await assert.rejects(
    agent.run('demo', [{ role: 'user', content: 'hi' }], new CancelToken(), () => {}, async () => false),
    /任务未完成：模型服务请求过多或额度不足/
  )
})

test('bidirectional todo tools and encrypted RDB token usage ledger persist and clean up accurately', async () => {
  const db = new DatabaseSync(':memory:')
  try {
    const History = historyPlatform(db)
    const history = await History.open({})
    await history.addTodos(['整理桌面工作区', '验证跨端流转'])
    const tools = mobileTools(
      items => history.addTodos(items),
      async () => true,
      () => history.listTodos(),
      (ids, done) => history.setTodosDoneBatch(ids, done)
    )
    assert.equal(tools.length, 4)
    const listTool = tools.find(t => t.name === 'list_todos')
    const completeTool = tools.find(t => t.name === 'complete_todos')
    const listed = await listTool.run('{}', new CancelToken())
    assert.match(listed, /#1 \[待完成\]/)
    assert.match(listed, /#2 \[待完成\]/)
    assert.match(mobilePreview('complete_todos', '{"ids":[1],"done":true}'), /标记为已完成：编号 #1/)
    assert.match(await completeTool.run('{"ids":[1],"done":true}', new CancelToken()), /已更新 1 条/)
    const updatedList = await listTool.run('{}', new CancelToken())
    assert.match(updatedList, /#1 \[已完成\]/)

    await history.begin(55, '统计用量会话', 'scope-desktop')
    await history.finish(55, 'assistant', '完成')
    const first = await history.recordUsage(55, 120, 80)
    assert.deepEqual(first, { promptTokens: 120, completionTokens: 80, calls: 1 })
    const second = await history.recordUsage(55, 200, 100)
    assert.deepEqual(second, { promptTokens: 320, completionTokens: 180, calls: 2 })
    assert.deepEqual(await history.loadUsage(55), { promptTokens: 320, completionTokens: 180, calls: 2 })
    await history.deleteTask(55)
    assert.deepEqual(await history.loadUsage(55), { promptTokens: 0, completionTokens: 0, calls: 0 })
  } finally {
    db.close()
  }
})

test('desktop directory workspace supports editing and branching messages without invoking mobile sandbox copy', async () => {
  const source = await readFile(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8')
  const pageMethods = (source.slice(source.indexOf('  private runConversation('), source.indexOf('  private async copyText(')) +
    source.slice(source.indexOf('  private mayRegenerate('), source.indexOf('  private track(')))
    .replace(/  private /g, '  ')
  const MockPage = Function('presentMessage', 'editAttachments', 'modelMessage', 'mobilePrompt', 'Agent',
    'CancelToken', 'Workspace', 'ModelTransport',
    stripTypeScriptTypes('class MockPage {\n' + pageMethods + '\n}') + '\nreturn MockPage')(
    presentMessage, editAttachments, modelMessage, mobilePrompt, Agent, CancelToken,
    class {
      static async forkMobile() { assert.fail('desktop directory mode must not copy mobile sandbox') }
    },
    class {
      async stream(_req, emit) {
        emit('data: ' + JSON.stringify({ choices: [{ index: 0, delta: { content: '桌面分支回答' }, finish_reason: 'stop' }] }) + '\n\n')
        emit('data: [DONE]\n\n')
      }
    }
  )

  const desktopWorkspace = { uri: 'file:///Users/work/project', tools: () => [] }
  const forked = []
  const page = Object.assign(new MockPage(), {
    mobile: false,
    ready: true,
    running: false,
    busy: false,
    offline: false,
    chatOnly: false,
    activeId: 101,
    configured: 'qwen-plus',
    endpoint: 'https://example.org/v1',
    projectGuide: '遵守桌面工作区规范',
    scope: 'scope:file:///Users/work/project',
    workspace: desktopWorkspace,
    turns: [
      { role: 'user', content: '分析目录结构' },
      { role: 'assistant', content: '初步分析' }
    ],
    timer: -1,
    editIndex: -1,
    editMessage: '',
    editAttachments: [],
    draft: '桌面未发草稿',
    attachments: [],
    preservedDrafts: new Map(),
    auditQueue: Promise.resolve(),
    currentScope(ws = this.workspace) { return 'scope:' + ws.uri },
    history: {
      async fork(...args) { forked.push(args) },
      async finish() {},
      async list() { return [] }
    },
    nextTaskId: () => 102,
    context: () => ({}),
    keyFor: async () => '',
    availableTools: () => [],
    showFolder: () => {},
    toBottom: () => {},
    decide: () => {},
    receive: () => {},
    ask: async () => ({ approved: false }),
    refreshSearch: () => {}
  })

  assert.equal(page.mayEdit(0), true)
  page.startEdit(0)
  page.editMessage = '重新分析目录并输出周报提纲'
  await page.resendEdit()
  assert.equal(page.activeId, 102)
  assert.equal(page.workspace, desktopWorkspace)
  assert.equal(forked.length, 1)
  assert.equal(page.turns.at(-1).content, '桌面分支回答')
  assert.equal(page.preservedDrafts.get(101).text, '桌面未发草稿')
})
