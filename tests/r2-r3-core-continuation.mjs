import assert from 'node:assert/strict'
import { test } from 'node:test'
import { DatabaseSync } from 'node:sqlite'
import { registerHooks } from 'node:module'
import { Agent, CancelToken } from '../entry/src/main/ets/core/Agent.ts'
import { modelMessage } from '../entry/src/main/ets/components/ChatPresentation.ts'
import { historyPlatform } from './support/history-rdb.mjs'
import {
  CONTINUATION_KEY,
  MAX_CONTINUATION_CHARS,
  encodeContinuationPayload,
  decodeContinuationPayload,
  matchContinuationProfile,
  registerContinuationSource,
  unregisterContinuationSource,
  captureContinuationState,
  deliverContinuationWant
} from '../entry/src/main/ets/platform/Continuation.ts'

registerHooks({
  resolve(name, context, next) { return next(name === '../core/Agent' ? name + '.ts' : name, context) }
})
const { mobileTools, mobilePreview } = await import('../entry/src/main/ets/platform/MobileTools.ts')

const doneResponse = 'data: ' + JSON.stringify({
  choices: [{ index: 0, delta: { content: 'ok' }, finish_reason: 'stop' }]
}) + '\n\ndata: [DONE]\n\n'

test('Agent encodes valid user images as OpenAI image_url parts and drops invalid/oversized entries', async () => {
  const validPng = 'data:image/png;base64,iVBORw0KGgo='
  const validJpeg = 'data:image/jpeg;base64,/9j/4AAQ'
  const invalidScheme = 'https://evil.example/a.png'
  const invalidMime = 'data:image/svg+xml;base64,PHN2Zz4='
  const oversized = 'data:image/webp;base64,' + 'A'.repeat(1500001)
  const requests = []
  const agent = new Agent({
    async stream(body, consume) {
      requests.push(JSON.parse(body))
      consume(doneResponse)
    }
  }, [], true)

  const history = [
    { role: 'user', content: '纯文本消息' },
    { role: 'assistant', content: '收到' },
    { role: 'user', content: '看这两张图', images: [validPng, invalidScheme, validJpeg, invalidMime, oversized, validPng, validPng, validPng] },
    { role: 'user', content: '全无效图片', images: [invalidScheme, invalidMime] }
  ]
  await agent.run('demo', history, new CancelToken(), () => {}, async () => false)
  const messages = requests[0].messages
  assert.equal(typeof messages[1].content, 'string')
  assert.equal(messages[1].content, '纯文本消息')
  assert.equal(typeof messages[2].content, 'string')
  assert.ok(Array.isArray(messages[3].content))
  assert.equal(messages[3].content[0].type, 'text')
  assert.equal(messages[3].content[0].text, '看这两张图')
  assert.equal(messages[3].content.length, 5)
  assert.equal(messages[3].content[1].type, 'image_url')
  assert.equal(messages[3].content[1].image_url.url, validPng)
  assert.equal(messages[3].content[2].image_url.url, validJpeg)
  assert.equal(typeof messages[4].content, 'string')
  assert.equal(messages[4].content, '全无效图片')

  const preserved = modelMessage({ role: 'user', content: '带图', images: [validPng] })
  assert.deepEqual(preserved.images, [validPng])
  assert.equal('images' in modelMessage({ role: 'user', content: '无图' }), false)
})

test('History migrates local_todos with due column and supports addTodoEntries and setTodoDue', async () => {
  const db = new DatabaseSync(':memory:')
  try {
    db.exec('CREATE TABLE local_todos(id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL UNIQUE, done INTEGER NOT NULL DEFAULT 0 CHECK(done IN (0,1)), created INTEGER NOT NULL)')
    db.prepare('INSERT INTO local_todos(text,done,created) VALUES(?,?,?)').run('旧待办', 0, 1000)

    const history = await historyPlatform(db).open({})
    const initial = await history.listTodos()
    assert.deepEqual(initial, [{ id: 1, text: '旧待办', done: false, created: 1000 }])

    const dueTs = new Date(2028, 4, 10, 14, 30).getTime()
    assert.equal(await history.addTodoEntries([
      { text: '旧待办', due: dueTs },
      { text: '新待办', due: dueTs },
      { text: '无截止待办' }
    ]), 2)
    const after = await history.listTodos()
    const oldItem = after.find(t => t.text === '旧待办')
    const newItem = after.find(t => t.text === '新待办')
    const plainItem = after.find(t => t.text === '无截止待办')
    assert.equal(oldItem.due, dueTs)
    assert.equal(newItem.due, dueTs)
    assert.equal('due' in plainItem, false)

    await history.setTodoDue(plainItem.id, dueTs + 60000)
    const updated = (await history.listTodos()).find(t => t.id === plainItem.id)
    assert.equal(updated.due, dueTs + 60000)
    await assert.rejects(history.setTodoDue(plainItem.id, -1))
  } finally {
    db.close()
  }
})

test('MobileTools supports list_todos due display and set_todo_due validation and preview', async () => {
  const dueTs = new Date(2028, 4, 10, 14, 30).getTime()
  let recorded
  const tools = mobileTools(
    async () => 0,
    async () => false,
    async () => [{ id: 3, text: '提交周报', done: false, due: dueTs }],
    async () => 0,
    async (id, due) => { recorded = { id, due }; return true }
  )
  const listTool = tools.find(t => t.name === 'list_todos')
  const dueTool = tools.find(t => t.name === 'set_todo_due')
  assert.ok(listTool && dueTool)
  const listText = await listTool.run('{}', new CancelToken())
  assert.match(listText, /#3 \[待完成\] 提交周报（截止：2028-05-10 14:30）/)

  const args = JSON.stringify({ id: 3, due: '2028-05-10 14:30' })
  assert.equal(mobilePreview('set_todo_due', args), '待办编号：#3\n提醒/截止时间（本地）：2028-05-10 14:30')
  assert.match(await dueTool.run(args, new CancelToken()), /已将待办 #3/)
  assert.deepEqual(recorded, { id: 3, due: dueTs })
  assert.match(mobilePreview('set_todo_due', JSON.stringify({ id: 0, due: '2028-05-10 14:30' })), /不会执行/)
  assert.match(mobilePreview('set_todo_due', JSON.stringify({ id: 3, due: '2027-02-29 10:00' })), /不会执行/)
})

test('Continuation encodes/decodes safely, strips secrets, truncates oldest turns, and queues cold-start restore', () => {
  const raw = encodeContinuationPayload({
    title: '跨设备续接测试',
    draft: '未发送草稿',
    turns: [{ role: 'user', content: '你好' }, { role: 'assistant', content: '你好！' }],
    steps: Array.from({ length: 40 }, (_, i) => 'step-' + i),
    modelHint: { address: 'https://api.example.com/v1/', model: 'demo-model', chatOnly: false },
    apiKey: 'sk-should-never-transfer'
  })
  assert.doesNotMatch(raw, /sk-should-never-transfer/)
  const decoded = decodeContinuationPayload(raw)
  assert.ok(decoded)
  assert.equal(decoded.version, 1)
  assert.equal(decoded.steps.length, 30)
  assert.equal(decoded.steps[0], 'step-10')
  assert.equal(decoded.truncated, false)

  const hugeTurns = Array.from({ length: 20 }, (_, i) => ({
    role: i % 2 === 0 ? 'user' : 'assistant',
    content: 'T' + i + ':' + 'x'.repeat(10000)
  }))
  const hugeRaw = encodeContinuationPayload({
    title: '超大会话',
    draft: 'draft',
    turns: hugeTurns,
    steps: [],
    modelHint: { address: 'https://api.example.com/v1', model: 'demo', chatOnly: true }
  })
  assert.ok(hugeRaw.length <= MAX_CONTINUATION_CHARS)
  const hugeDecoded = decodeContinuationPayload(hugeRaw)
  assert.ok(hugeDecoded)
  assert.equal(hugeDecoded.truncated, true)
  assert.ok(hugeDecoded.turns.length < hugeTurns.length)
  assert.ok(hugeDecoded.turns.at(-1).content.startsWith('T19:'))

  assert.equal(decodeContinuationPayload('not-json'), undefined)
  assert.equal(decodeContinuationPayload(JSON.stringify({ version: 2 })), undefined)

  const profiles = [
    { id: 'p1', address: 'https://api.example.com/v1', model: 'demo-model', chatOnly: true },
    { id: 'p2', address: 'https://api.example.com/v1/', model: 'DEMO-MODEL', chatOnly: false }
  ]
  assert.equal(matchContinuationProfile(profiles, decoded.modelHint)?.id, 'p2')
  assert.equal(matchContinuationProfile(profiles, { address: 'https://other.example/v1', model: 'demo-model', chatOnly: false }), undefined)

  unregisterContinuationSource()
  let restored
  assert.equal(deliverContinuationWant({ [CONTINUATION_KEY]: raw }), true)
  assert.equal(restored, undefined)
  registerContinuationSource(() => raw, payload => { restored = payload })
  assert.equal(restored?.title, '跨设备续接测试')
  assert.equal(captureContinuationState(), raw)
  unregisterContinuationSource()
})
