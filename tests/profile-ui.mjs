import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { stripTypeScriptTypes } from 'node:module'
import test from 'node:test'

const source = await readFile(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8')
function methods(start, stop) {
  return source.slice(source.indexOf('  private ' + start), source.indexOf('  private ' + stop))
    .replace(/  private /g, '  ')
}
const profileMethods = methods('readProfiles(', 'async settings(')
const scopeMethods = methods('currentScope(', 'nextTaskId(')
const searchMethods = methods('setQuery(', 'async openTask(')
const snippetMethod = source.slice(source.indexOf('  private snippetParts('),
  source.indexOf('  @Builder\n  sessionRow(')).replace('  private ', '  ')
const workspaceOpens = []
class Workspace {
  uri = ''
  async openMobile(context, id) {
    workspaceOpens.push(id)
    this.uri = 'mobile:' + id
  }
}
const Page = Function('Workspace','LEGACY_PROFILE_ID', 'setTimeout', stripTypeScriptTypes(
  'class Page {\n' + profileMethods + scopeMethods + searchMethods + snippetMethod + '\n}') + '\nreturn Page')(
  Workspace, 'legacy', () => 1)

function makePage() {
  workspaceOpens.length = 0
  const alpha = { id: 'legacy', name: 'Alpha', address: 'https://example.com', model: 'model', search: '', chatOnly: false }
  const beta = { ...alpha, id: 'beta', name: 'Beta' }
  const page = new Page()
  const revisions = new Map([[alpha.id, ''], [beta.id, 'account-b']])
  let active = alpha
  Object.assign(page, {
    workspace: { uri: 'mobile:14' }, mobile: true, panel: '', scope: '', tip: '',
    draft: '未发送文字', attachments: [], busy: false, running: false, editIndex: -1,
    profilesStore: {
      list: () => [alpha, beta], active: () => active, scopeRevision: (id) => revisions.get(id) ?? '', activeId: () => active.id,
      select: (id) => { active = id === alpha.id ? alpha : beta }
    },
    context: () => ({}),
    showFolder() {},
    fresh(keepDraft) {
      this.workspace = { uri: '' }
      this.scope = ''
      this.activeId = 0
      if (!keepDraft) this.draft = ''
    },
    searchRevision: 0, searchTimer: -1, searchHits: [], searchPending: false
  })
  page.readProfiles()
  return { page, alpha, beta, revisions, workspaceOpens }
}

test('same endpoint and model are isolated across saved profiles and across credential revisions', () => {
  const { page, alpha, beta, revisions } = makePage()
  const original = page.currentScope()
  assert.deepEqual(JSON.parse(original), ['https://example.com', 'model', '', 'mobile:14', false])
  assert.notEqual(page.scopeFor(beta, page.workspace), original)
  revisions.set(alpha.id, 'new-account')
  page.readProfiles()
  assert.notEqual(page.currentScope(), original)
  assert.equal(JSON.parse(page.currentScope())[3], 'mobile:14')
})

for (const state of ['none', 'matched', 'unmatched', 'old-key']) {
  test('selecting current only dismisses the selector when the session is ' + state, async () => {
    const { page, alpha, beta, revisions } = makePage()
    const original = state === 'matched' || state === 'old-key' ? page.currentScope() :
      state === 'unmatched' ? page.scopeFor(beta, page.workspace) : ''
    if (state === 'old-key') {
      revisions.set(alpha.id, 'new-key')
      page.readProfiles()
      assert.equal(page.matchingProfile(), undefined)
    }
    page.scope = original
    page.activeId = original ? 14 : 0
    page.panel = 'profiles'
    page.profileSource = 'menu'
    page.attachments = ['attachments/draft.md']
    let touched = false
    page.history = { rebindScope: async () => { touched = true } }
    page.profilesStore.select = () => { touched = true }
    await page.selectProfile(alpha.id)
    assert.equal(page.panel, 'menu')
    assert.equal(page.scope, original)
    assert.deepEqual(page.attachments, ['attachments/draft.md'])
    assert.equal(touched, false)
  })
}

test('migration checks attachments and requires explicit approval before rebind', async () => {
  const { page, alpha, beta } = makePage()
  const original = page.currentScope()
  const target = page.scopeFor(beta, page.workspace)
  const calls = []
  const turns = [{ role: 'user', content: 'hello' }]
  page.scope = original
  page.activeId = 14
  page.turns = turns
  page.history = { rebindScope: async (...args) => { calls.push(args) } }
  page.attachments = ['attachments/not-sent.md']
  await page.selectProfile(beta.id)
  assert.equal(page.profileId, alpha.id)
  assert.deepEqual(calls, [])
  page.attachments = []
  await page.selectProfile(beta.id)
  assert.equal(page.panel, 'profile-change')
  assert.equal(page.profileChangeTarget, beta)
  assert.equal(page.profileCanContinue, true)
  assert.deepEqual(calls, [])
  page.cancelProfileChange()
  assert.equal(page.panel, 'profiles')
  await page.finishProfileChange(true)
  assert.deepEqual(calls, [])
  await page.selectProfile(beta.id)
  await page.finishProfileChange(true)
  assert.equal(page.profileId, beta.id)
  assert.equal(page.scope, target)
  assert.equal(page.activeId, 14)
  assert.equal(page.turns, turns)
  assert.equal(page.draft, '未发送文字')
  assert.deepEqual(calls, [[14, original, target]])
  assert.equal(page.busy, false)
})

test('mismatched original can be restored without mutation or replaced by a new conversation', async () => {
  const { page, alpha, beta, revisions } = makePage()
  const original = page.currentScope()
  const calls = []
  page.scope = original
  page.activeId = 14
  page.history = { rebindScope: async (...args) => { calls.push(args) } }
  page.profilesStore.select(beta.id)
  page.readProfiles()
  await page.selectProfile(alpha.id)
  assert.equal(page.profileId, alpha.id)
  assert.equal(page.scope, original)
  assert.equal(page.activeId, 14)
  revisions.set(alpha.id, 'replaced-key')
  page.readProfiles()
  assert.equal(page.matchingProfile(), undefined)
  await page.selectProfile(beta.id)
  assert.equal(page.profileCanContinue, false)
  await page.finishProfileChange(true)
  assert.equal(page.scope, original)
  assert.equal(page.profileId, alpha.id)
  await page.finishProfileChange(false)
  assert.equal(page.scope, '')
  assert.equal(page.profileId, beta.id)
  assert.equal(page.draft, '未发送文字')
  assert.deepEqual(calls, [])
})

test('switch to pure chat closes the workspace and later reactivation waits for authorization', async () => {
  const { page, alpha, beta, workspaceOpens } = makePage()
  beta.chatOnly = true
  const original = page.currentScope()
  const calls = []
  page.scope = original
  page.activeId = 14
  page.history = { rebindScope: async (...args) => { calls.push(args) } }
  await page.selectProfile(beta.id)
  assert.equal(page.workspace.uri, 'mobile:14')
  await page.finishProfileChange(true)
  const pureScope = page.currentScope()
  assert.equal(page.workspace.uri, '')
  assert.equal(page.scope, pureScope)
  await page.selectProfile(alpha.id)
  assert.deepEqual(workspaceOpens, [])
  page.cancelProfileChange()
  assert.deepEqual(workspaceOpens, [])
  await page.selectProfile(alpha.id)
  await page.finishProfileChange(true)
  assert.deepEqual(workspaceOpens, [14])
  assert.deepEqual(calls, [[14, original, pureScope], [14, pureScope, original]])
})

test('failed profile selection rolls the session scope back', async () => {
  const { page, alpha, beta } = makePage()
  const original = page.currentScope()
  const target = page.scopeFor(beta, page.workspace)
  const calls = []
  page.scope = original
  page.activeId = 14
  page.history = { rebindScope: async (...args) => { calls.push(args) } }
  const select = page.profilesStore.select
  page.profilesStore.select = (id) => { if (id === beta.id) throw new Error('selection failed'); select(id) }
  await page.selectProfile(beta.id)
  assert.deepEqual(calls, [])
  await page.finishProfileChange(true)
  assert.deepEqual(calls, [[14, original, target], [14, target, original]])
  assert.equal(page.profileId, alpha.id)
  assert.equal(page.scope, original)
  assert.equal(page.busy, false)
})


test('obsolete search results cannot overwrite the latest query or restore a cleared query', async () => {
  const { page } = makePage()
  const resolvers = new Map()
  page.history = { search: (query) => new Promise((resolve) => resolvers.set(query, resolve)) }
  page.searchRevision = 1
  const old = page.readSearch('old', 1)
  page.searchRevision = 2
  const current = page.readSearch('now', 2)
  resolvers.get('now')(['current'])
  await current
  resolvers.get('old')(['obsolete'])
  await old
  assert.deepEqual(page.searchHits, ['current'])
  const last = page.readSearch('late', 2)
  page.setQuery('')
  resolvers.get('late')(['late'])
  await last
  assert.deepEqual(page.searchHits, [])
  assert.equal(page.searchPending, false)
})

test('search reveal uses viewport-relative position with the current scroll offset', () => {
  const { page } = makePage()
  page.matchRevision = 4
  page.matchingIndex = 2
  const scrolls = []
  page.getUIContext = () => ({
    px2vp: (pixels) => pixels / 2,
    getComponentUtils: () => ({
      getRectangleById: (id) => ({ windowOffset: { y: id === 'transcript-viewport' ? 100 : 420 }, size: { height: 50 } })
    })
  })
  page.scroll = { currentOffset: () => ({ yOffset: 200 }), scrollTo: (position) => scrolls.push(position) }
  page.scrollToMatch(2, 4, 0)
  page.scrollToMatch(2, 3, 0)
  assert.deepEqual(scrolls, [{ xOffset: 0, yOffset: 348 }])
})

test('multiline Markdown snippets expose the case-preserved keyword after a short single-line prefix', () => {
  const { page } = makePage()
  page.query = 'text'
  assert.deepEqual(page.snippetParts('…这里是较长的表格前文\n\n```TeXt\n\t表格正文'), {
    before: '…格前文 ```',
    match: 'TeXt',
    after: ' 表格正文'
  })
  page.query = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'
  const longMatch = page.snippetParts('很长的前置内容abcdefghijklmnopqrstuvwxyz尾部')
  assert.deepEqual(longMatch, { before: '…置内容', match: 'abcdefghijklmnopqrstuvwx', after: '…' })
})

test('revealing a hit restores its saved reply version while preserving other local previews', () => {
  const { page } = makePage()
  page.turns = [{ role: 'assistant' }, { role: 'assistant' }]
  page.viewedVersions = [2, 1]
  page.matchRevision = 0
  page.showMatch(1)
  assert.equal(page.matchingIndex, 1)
  assert.deepEqual(page.viewedVersions, [2, -1])
})
