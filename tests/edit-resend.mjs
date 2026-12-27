import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { stripTypeScriptTypes } from 'node:module'
import test from 'node:test'
import { presentMessage, editAttachments, modelMessage } from '../entry/src/main/ets/components/ChatPresentation.ts'
import { mobilePrompt } from '../entry/src/main/ets/platform/Navigation.ts'
import { Agent, CancelToken } from '../entry/src/main/ets/core/Agent.ts'

const source = await readFile(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8')
const pageMethods = (source.slice(source.indexOf('  private runConversation('), source.indexOf('  private async copyText(')) +
  source.slice(source.indexOf('  private mayRegenerate('), source.indexOf('  private track(')))
  .replace(/  private /g, '  ')
const pageClass = Function('presentMessage', 'editAttachments', 'modelMessage', 'mobilePrompt', 'Agent',
  'CancelToken', 'Workspace', 'ModelTransport',
  stripTypeScriptTypes('class MockPage {\n' + pageMethods + '\n}') + '\nreturn MockPage')

const earlier = mobilePrompt('初次输入', ['attachments/earlier.md'])
const original = mobilePrompt('待改内容', ['attachments/original.md', 'attachments/earlier.md'])
const later = mobilePrompt('之后的消息', ['attachments/later.md'])
const turns = [
  { role: 'user', content: earlier },
  { role: 'assistant', content: '前文' },
  { role: 'user', content: original },
  { role: 'assistant', content: '旧回答' },
  { role: 'user', content: later }
]

function setup(fail = false) {
  const calls = []
  class Workspace {
    uri = ''
    static async forkMobile(_, sourceId, targetId, paths) { calls.push(['copy', sourceId, targetId, paths]) }
    static async deleteMobileTask(_, id) { calls.push(['clean', id]) }
    async openMobile(_, id) { this.uri = 'mobile:' + id }
    tools() { return [] }
  }
  class Transport {
    async stream(request, emit) {
      calls.push(['chat', JSON.parse(request).messages.filter(({ role }) => role !== 'system')])
      emit('data: ' + JSON.stringify({ choices: [{ index: 0, delta: { content: '新回答' }, finish_reason: 'stop' }] }) + '\n\n')
      emit('data: [DONE]\n\n')
    }
  }
  const Page = pageClass(presentMessage, editAttachments, modelMessage, mobilePrompt, Agent, CancelToken,
    Workspace, Transport)
  const workspace = new Workspace()
  workspace.uri = 'mobile:11'
  const page = Object.assign(new Page(), {
    mobile: true, ready: true, running: false, busy: false, offline: false, activeId: 11, configured: 'model',
    scope: 'scope:mobile:11', workspace, turns, topic: '', timer: -1, editIndex: -1, editMessage: '',
    editAttachments: [], draft: '未发送的草稿', attachments: ['attachments/pending.md'],
    preservedDrafts: new Map(), auditQueue: Promise.resolve(),
    currentScope: function (next = this.workspace) { return 'scope:' + next.uri },
    history: {
      async fork(...args) {
        calls.push(['fork', ...args])
        if (fail) throw new Error('fork failed')
      },
      async finish(...args) { calls.push(['finish', ...args]) },
      async list() { return [] }
    },
    nextTaskId: () => 12, context: () => ({}), keyFor: async () => '', availableTools: () => [],
    showFolder: () => {}, toBottom: () => {}, decide: () => {}, receive: () => {},
    ask: async () => false
  })
  return { page, workspace, calls }
}

test('editing an older message retains only attachments from that message and its prefix', () => {
  assert.deepEqual(editAttachments(turns, 2), ['attachments/earlier.md', 'attachments/original.md'])
  assert.deepEqual(editAttachments(turns, 0), ['attachments/earlier.md'])
})

test('resend creates one new task with the edited prefix and preserves the source draft with its workspace', async () => {
  const { page, workspace, calls } = setup()
  page.startEdit(2)
  assert.equal(page.editMessage, '待改内容')
  page.editMessage = '改后内容'
  await Promise.all([page.resendEdit(), page.resendEdit()])
  assert.equal(page.activeId, 12)
  const prompt = mobilePrompt('改后内容', ['attachments/original.md', 'attachments/earlier.md'])
  assert.deepEqual(calls[0], ['copy', 11, 12, ['attachments/earlier.md', 'attachments/original.md']])
  assert.deepEqual(calls[1], ['fork', 11, 12, 'scope:mobile:11', 'scope:mobile:12', 2, original, prompt])
  assert.deepEqual(calls[2], ['chat', [turns[0], turns[1], { role: 'user', content: prompt }].map(modelMessage)])
  assert.deepEqual(calls[3], ['finish', 12, 'assistant', '新回答'])
  assert.deepEqual(page.preservedDrafts.get(11), {
    text: '未发送的草稿', attachments: ['attachments/pending.md'], workspace
  })
  assert.deepEqual(page.attachments, [])
  assert.equal(page.editIndex, -1)
  assert.equal(turns[2].content, original)
})

test('a failed fork keeps the original session and edit available for retry', async () => {
  const { page, workspace, calls } = setup(true)
  let scrolls = 0
  page.toBottom = () => { scrolls++ }
  page.startEdit(2)
  page.editMessage = '保留这个改动'
  await page.resendEdit()
  assert.deepEqual(calls.map((call) => call[0]), ['copy', 'fork', 'clean'])
  assert.equal(page.activeId, 11)
  assert.equal(page.workspace, workspace)
  assert.equal(page.draft, '未发送的草稿')
  assert.equal(page.editIndex, 2)
  assert.equal(page.editMessage, '保留这个改动')
  assert.equal(page.busy, false)
  assert.equal(scrolls, 0)
})

test('editing holds the reading position and blocks conflicting transcript mutations', async () => {
  const { page, calls } = setup()
  page.toBottom = () => assert.fail('entering edit must keep the current reading position')
  page.startEdit(2)
  page.startEdit(0)
  await page.regenerate(3)
  await page.switchVersion(3, 1)
  assert.equal(page.editIndex, 2)
  assert.equal(page.editMessage, '待改内容')
  assert.deepEqual(calls, [])
})
