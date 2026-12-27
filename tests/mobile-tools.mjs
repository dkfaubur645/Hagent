import assert from 'node:assert/strict'
import { test } from 'node:test'
import { registerHooks } from 'node:module'
import { Agent, CancelToken } from '../entry/src/main/ets/core/Agent.ts'

registerHooks({
  resolve(name, context, next) { return next(name === '../core/Agent' ? name + '.ts' : name, context) }
})
const { mobileTools, mobilePreview } = await import('../entry/src/main/ets/platform/MobileTools.ts')

const todoName = 'add_todos'
const calendarName = 'create_calendar_event'
const event = { title: ' 团队讨论 ', start: '2028-02-29T09:15', end: '2028-02-29 10:30', notes: '第一行\n第二行🌱' }
const response = (calls = []) => 'data: ' + JSON.stringify({ choices: [{
  index: 0,
  delta: calls.length ? { tool_calls: calls.map(([name, args], index) => ({
    index, id: 'call_' + index, type: 'function', function: { name, arguments: JSON.stringify(args) }
  })) } : { content: '完成' },
  finish_reason: calls.length ? 'tool_calls' : 'stop'
}] }) + '\n\ndata: [DONE]\n\n'

test('mobile functions preview exactly the normalized arguments and reject malformed inputs', async () => {
  let added
  let calendarArgs
  const [todo, calendar] = mobileTools(async items => { added = items; return items.length },
    async (...args) => { calendarArgs = args; return false })
  const todos = JSON.stringify({ items: [' 文档📎 ', '文档📎', '回复邮件'] })
  assert.equal(mobilePreview(todoName, todos), '• 文档📎\n• 回复邮件')
  assert.match(await todo.run(todos, new CancelToken()), /已添加 2 条/)
  assert.deepEqual(added, ['文档📎', '回复邮件'])
  const raw = JSON.stringify(event)
  assert.match(mobilePreview(calendarName, raw), /团队讨论.*\n.*2028-02-29 09:15.*\n.*2028-02-29 10:30.*\n备注：第一行\n第二行🌱/)
  assert.match(await calendar.run(raw, new CancelToken()), /未保存/)
  assert.deepEqual(calendarArgs, ['团队讨论', new Date(2028, 1, 29, 9, 15).getTime(),
    new Date(2028, 1, 29, 10, 30).getTime(), event.notes])
  assert.equal(mobilePreview('read_file', '{}'), '')
  for (const invalid of [{ start: '2027-02-29 09:00' }, { start: '2028-02-29 24:00' },
    { start: '2028-02-29T09:00Z' }, { start: '2028-02-29 09:00\n' },
    { end: '2028-02-29 09:15' }, { title: 'a\u202eb' }, { notes: 'a\0b' }, { secret: 'ignored' }]) {
    const rawInvalid = JSON.stringify({ ...event, ...invalid })
    assert.match(mobilePreview(calendarName, rawInvalid), /不会执行/)
    await assert.rejects(calendar.run(rawInvalid, new CancelToken()))
  }
  for (const items of [[], ['空白后', ' '], ['一\n二'], Array(31).fill('一'), ['🎧'.repeat(201)]]) {
    const rawInvalid = JSON.stringify({ items })
    assert.match(mobilePreview(todoName, rawInvalid), /不会执行/)
    await assert.rejects(todo.run(rawInvalid, new CancelToken()))
  }
})

test('Agent approves mobile requests once, rejects invalid input first, and reports calendar cancel', async () => {
  const requests = [], reviewed = [], events = []
  let todoRuns = 0
  let calendarRuns = 0
  const replies = [
    response([[todoName, { items: [' '] }], [todoName, { items: ['拒绝'] }], [todoName, { items: ['重试'] }],
      [calendarName, event], [calendarName, { ...event, title: '同轮再打开' }]]),
    response()
  ]
  const agent = new Agent({ async stream(body, consume) { requests.push(JSON.parse(body)); consume(replies.shift()) } },
    mobileTools(async () => { todoRuns++; return 1 }, async () => { calendarRuns++; return false }), true)
  await agent.run('demo', [], new CancelToken(), event => events.push(event), async (name, args) => {
    reviewed.push([name, mobilePreview(name, args)])
    return name === calendarName
  })
  assert.deepEqual(reviewed.map(([name]) => name), [todoName, calendarName])
  assert.equal(todoRuns, 0)
  assert.equal(calendarRuns, 1)
  const system = requests[0].messages[0].content
  assert.match(system, /Hagent.*本地时间/)
  assert.match(system, /add_todos/)
  assert.match(system, /create_calendar_event/)
  const results = requests[1].messages.filter(message => message.role === 'tool')
  assert.match(results[0].content, /未执行/)
  assert.match(results[2].content, /已拒绝/)
  assert.match(results[3].content, /未保存/)
  assert.match(results[4].content, /请勿再次打开/)
  assert.ok(events.some(event => event.type === 'result' && event.text.includes('未保存')))
})

test('pure chat identifies unavailable write actions without suggesting mobile tools', async () => {
  const agent = new Agent({ async stream(body, consume) {
    const request = JSON.parse(body)
    assert.equal(request.tools, undefined)
    assert.match(request.messages[0].content, /纯对话.*不要声称已写入/)
    assert.doesNotMatch(request.messages[0].content, /add_todos|create_calendar_event|attachments\//)
    consume(response())
  } }, [], true)
  await agent.run('demo', [], new CancelToken(), () => {}, async () => false)
})

test('an approved todo result reaches the next model turn before calendar gets its own approval', async () => {
  const steps = []
  const approval = Promise.withResolvers()
  const awaitingApproval = Promise.withResolvers()
  const replies = [response([[todoName, { items: [' 发送报告 ', '发送报告'] }]]),
    response([[calendarName, event]]), response()]
  let turn = 0
  const transport = { async stream(body, consume) {
    const messages = JSON.parse(body).messages
    if (turn === 1) assert.match(messages.at(-1).content, /已添加 1 条本机待办/)
    if (turn === 2) assert.match(messages.at(-1).content, /确认保存/)
    consume(replies[turn++])
  } }
  const tools = mobileTools(async items => { steps.push(items[0]); return items.length },
    async title => { steps.push(title); return true })
  const agent = new Agent(transport, tools, true)
  const run = agent.run('demo', [], new CancelToken(), () => {}, async (name, args) => {
    if (name === todoName) {
      steps.push(mobilePreview(name, args))
      awaitingApproval.resolve()
      return approval.promise
    }
    steps.push('审批日程')
    return true
  })
  await awaitingApproval.promise
  assert.deepEqual(steps, ['• 发送报告'])
  approval.resolve(true)
  assert.equal(await run, '完成')
  assert.deepEqual(steps, ['• 发送报告', '发送报告', '审批日程', '团队讨论'])
  assert.equal(turn, 3)
})

test('stopping while the calendar editor is pending prevents a follow-up model request', async () => {
  const opened = Promise.withResolvers()
  const nativeResult = Promise.withResolvers()
  const signal = new CancelToken()
  let requests = 0
  const tools = mobileTools(async () => assert.fail('unexpected todo write'), async () => {
    opened.resolve()
    return nativeResult.promise
  })
  const agent = new Agent({ async stream(_, consume) {
    requests++
    consume(response([[calendarName, event]]))
  } }, tools, true)
  const run = agent.run('demo', [], signal, () => {}, async () => true)
  await opened.promise
  signal.cancel()
  await assert.rejects(run, /已取消/)
  nativeResult.resolve(true)
  assert.equal(requests, 1)
})
