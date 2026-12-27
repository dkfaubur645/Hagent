import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { stripTypeScriptTypes } from 'node:module'
import test from 'node:test'
import { CancelToken } from '../entry/src/main/ets/core/Agent.ts'
import { appendPhoneText } from '../entry/src/main/ets/platform/Navigation.ts'

const source = await readFile(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8')
function methods(start, stop) {
  return source.slice(source.indexOf('  private ' + start), source.indexOf('  private ' + stop))
    .replace(/  private /g, '  ')
}
const methodsUnderTest = methods('enqueuePhoneInput(', 'async recognizePhoneImage(') +
  methods('async settingsKey(', 'async clearKey(') + methods('async sharePhoneText(', 'stopReading(')
const makePageType = Function('appendPhoneText', 'PHONE_TEXT_LIMIT', 'CancelToken',
  'validateEndpoint', 'validateSearchTemplate', 'listModels', 'probeModel', 'shareText',
  stripTypeScriptTypes('class Page {\n' + methodsUnderTest + '\n}') + '\nreturn Page')

function makePage({ listModels = async () => [], probeModel = async () => '', shareText = async () => {} } = {}) {
  const Page = makePageType(appendPhoneText, 12000, CancelToken, () => {}, () => {}, listModels, probeModel, shareText)
  return Object.assign(new Page(), {
    ready: true, mobile: true, running: false, busy: false, editIndex: -1, panel: '',
    activeId: 0, attachments: [], draft: '', phoneInputs: [], utilitySources: new Map(),
    openMobilePanel(panel) { this.panel = panel },
    dismissKeyboard() {},
    context: () => ({}),
    copied: [],
    copyText(text) { this.copied.push(text) },
    showTodos() { this.openUtility('todos') },
    newTaskCount: 0,
    newTask() { this.newTaskCount++ },
    currentScope: () => 'test-scope',
    scope: ''
  })
}

test('cold shared text opens a cancellable preview without changing the draft', () => {
  const page = makePage()
  page.ready = false
  const input = { kind: 'share', text: 'https://example.com/' }
  page.enqueuePhoneInput(input)
  assert.equal(page.panel, '')
  assert.equal(page.draft, '')
  page.ready = true
  page.offerIdlePhoneInput()
  assert.equal(page.panel, 'intake')
  assert.equal(page.intakeInput, input)
  assert.equal(page.draft, '')
  page.closeUtility()
  assert.equal(page.panel, '')
  assert.equal(page.draft, '')
  assert.deepEqual(page.phoneInputs, [])
})

test('external inputs wait for idle, and require review before appending to an existing draft', () => {
  const page = makePage()
  page.activeId = 42
  page.draft = '保留这份草稿'
  page.attachments = ['attachments/draft.md']
  page.panel = 'settings'
  page.enqueuePhoneInput({ kind: 'share', text: '外部材料' })
  page.openQueuedPhoneInput()
  assert.equal(page.panel, 'settings')
  page.panel = ''
  page.running = true
  page.openQueuedPhoneInput()
  assert.equal(page.panel, '')
  page.running = false
  page.pending = 'create_calendar_event'
  page.openQueuedPhoneInput()
  assert.equal(page.panel, '')
  page.pending = ''
  page.offerIdlePhoneInput()
  assert.equal(page.panel, '')
  page.openQueuedPhoneInput()
  assert.equal(page.draft, '保留这份草稿')
  page.insertPhoneText('审阅后的文字')
  assert.equal(page.draft, '保留这份草稿\n\n审阅后的文字')
  assert.deepEqual(page.attachments, ['attachments/draft.md'])
  assert.equal(page.activeId, 42)
})

test('an OCR shortcut stages navigation and an oversized edited preview can return to the inbox', () => {
  const page = makePage()
  page.enqueuePhoneInput({ kind: 'ocr', text: '' })
  assert.equal(page.panel, '')
  page.openQueuedPhoneInput()
  assert.equal(page.panel, 'ocr-confirm')
  page.closeUtility()
  const fullDraft = 'a'.repeat(11999)
  page.draft = fullDraft
  page.openIntake({ kind: 'ocr', text: '图片文字' })
  page.insertPhoneText('校对后的文字')
  assert.equal(page.panel, 'intake')
  assert.equal(page.draft, fullDraft)
  assert.match(page.intakeError, /12000/)
  page.deferIntake()
  assert.deepEqual(page.phoneInputs, [{ kind: 'ocr', text: '校对后的文字' }])
  page.openQueuedPhoneInput()
  assert.equal(page.panel, 'intake')
  assert.equal(page.draft, fullDraft)
})

test('model fetch leaves manual entry intact and refuses to send a credential over HTTP', async () => {
  const calls = []
  const page = makePage({ listModels: async (url, key) => {
    calls.push([url, key])
    return ['model/a', 'model/b']
  } })
  Object.assign(page, {
    editUrl: 'https://example.com/v1/',
    editModel: 'typed/model',
    editKey: '',
    editProfileId: 'test',
    profilesStore: { secret: async () => 'option-key' }
  })
  await page.fetchModelChoices()
  assert.deepEqual(calls, [['https://example.com/v1', 'option-key']])
  assert.equal(page.editModel, 'typed/model')
  page.modelFilter = 'MODEL/B'
  assert.deepEqual(page.filteredModels(), ['model/b'])
  page.editUrl = 'http://127.0.0.1:8000/v1'
  await page.fetchModelChoices()
  assert.equal(calls.length, 1)
  assert.match(page.settingsTip, /HTTP/)
  assert.equal(page.busy, false)
})

test('connection tests explicitly choose text or tool probing without saving a configuration', async () => {
  const calls = []
  const page = makePage({ probeModel: async (url, key, model, signal, withTools) => {
    assert.equal(signal.cancelled, false)
    calls.push({ url, key, model, withTools })
    return withTools ? '已验证工具调用' : '已验证文本回复'
  } })
  Object.assign(page, {
    editName: '', editUrl: 'https://example.com/v1', editModel: 'model/a', editSearch: '',
    editKey: '', editProfileId: '',
    profilesStore: { save: () => assert.fail('testing must not save settings') }
  })
  page.editChatOnly = true
  await page.saveConfig(true)
  assert.equal(page.settingsTip, '已验证文本回复')
  page.editChatOnly = false
  await page.saveConfig(true)
  assert.equal(page.settingsTip, '已验证工具调用')
  assert.deepEqual(calls.map((call) => call.withTools), [false, true])
  assert.equal(page.busy, false)
})


test('idle desktop shortcuts open todos or a new conversation while a draft defers navigation', () => {
  const page = makePage()
  page.enqueuePhoneInput({ kind: 'todos', text: '' })
  assert.equal(page.panel, 'todos')
  assert.deepEqual(page.phoneInputs, [])
  page.closeUtility()
  page.enqueuePhoneInput({ kind: 'new', text: '' })
  assert.equal(page.newTaskCount, 1)
  assert.deepEqual(page.phoneInputs, [])
  page.draft = '保留'
  page.enqueuePhoneInput({ kind: 'new', text: '' })
  assert.equal(page.newTaskCount, 1)
  assert.equal(page.draft, '保留')
  assert.deepEqual(page.phoneInputs, [{ kind: 'new', text: '' }])
})

test('failed system sharing keeps the todo panel and copies only after explicit selection', async () => {
  const page = makePage({ shareText: async () => { throw new Error('系统分享不可用') } })
  const text = '本机待办清单'
  page.panel = 'todos'
  await page.sharePhoneText(text)
  assert.equal(page.panel, 'todos')
  assert.equal(page.shareRecoveryMessage, '系统分享不可用')
  assert.equal(page.shareRecoveryText, text)
  assert.deepEqual(page.copied, [])
  page.closeShareRecovery(false)
  assert.equal(page.panel, 'todos')
  assert.equal(page.shareRecoveryText, '')
  assert.deepEqual(page.copied, [])
  await page.sharePhoneText(text)
  page.closeShareRecovery(true)
  assert.equal(page.panel, 'todos')
  assert.deepEqual(page.copied, [text])
})

