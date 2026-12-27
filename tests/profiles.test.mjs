import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { stripTypeScriptTypes } from 'node:module'
import { test } from 'node:test'
import { randomUUID } from 'node:crypto'

const platform = await readFile(new URL('../entry/src/main/ets/platform/Profiles.ets', import.meta.url), 'utf8')
const network = await readFile(new URL('../entry/src/main/ets/network/Network.ets', import.meta.url), 'utf8')
const service = stripTypeScriptTypes(platform.slice(platform.indexOf('export interface ModelProfile')).replaceAll('export ', ''))
const vault = stripTypeScriptTypes(network.slice(network.indexOf('export class Vault'), network.indexOf('interface WebArgs')).replace('export ', ''))
const validators = stripTypeScriptTypes(network.slice(network.indexOf('function hostname'), network.indexOf('// IPv6 and noncanonical')).replaceAll('export ', ''))

const endpoint = 'https://api.example.com/v1'
const legacy = { address: endpoint, model: 'legacy-model', search: '', chatOnly: false }
const draft = { id: '', name: '同服务测试', address: endpoint, model: 'model-b', search: '', chatOnly: true }
const alias = 'harmonyoffice.model.key.v1'

function platformMock() {
  const disk = new Map()
  const prefs = new Map()
  const assets = new Map()
  const faults = { flush: false, remove: false }
  const Tag = { ALIAS: 'alias', ACCESSIBILITY: 'accessibility', SECRET: 'secret', CONFLICT_RESOLUTION: 'resolve', RETURN_TYPE: 'result' }
  const label = (query) => new TextDecoder().decode(query.get(Tag.ALIAS))
  const notFound = () => Object.assign(new Error('missing asset'), { code: 404 })
  const asset = {
    Tag, Accessibility: { DEVICE_FIRST_UNLOCKED: 1 }, ConflictResolution: { OVERWRITE: 1 },
    ReturnType: { ALL: 1 }, ErrorCode: { NOT_FOUND: 404 },
    async add(values) { assets.set(label(values), values.get(Tag.SECRET)) },
    async query(query) {
      if (!assets.has(label(query))) throw notFound()
      return [new Map([[Tag.SECRET, assets.get(label(query))]])]
    },
    async remove(query) {
      if (faults.remove) throw new Error('asset unavailable')
      if (!assets.delete(label(query))) throw notFound()
    }
  }
  const preferences = {
    getPreferencesSync(_ctx, { name }) {
      assert.equal(name, 'hagent_model_profiles')
      return {
        getSync: (key, fallback) => prefs.get(key) ?? fallback,
        putSync: (key, value) => prefs.set(key, value),
        flushSync() {
          if (faults.flush) throw new Error('disk unavailable')
          for (const [key, value] of prefs) disk.set(key, value)
        }
      }
    }
  }
  const util = {
    TextEncoder: { create: () => ({ encodeInto: (text) => new TextEncoder().encode(text) }) },
    TextDecoder: { create: () => ({ decodeToString: (bytes) => new TextDecoder().decode(bytes) }) },
    generateRandomUUID: randomUUID
  }
  const ProfileStore = Function('asset', 'preferences', 'util', vault + validators + service + '\nreturn ProfileStore')(
    asset, preferences, util)
  return {
    assets, disk, faults,
    open(old = legacy) { return ProfileStore.open({}, old) },
    restart() {
      prefs.clear()
      for (const [key, value] of disk) prefs.set(key, value)
      return ProfileStore.open({}, legacy)
    },
    writeLegacy(address = endpoint) {
      assets.set(alias, util.TextEncoder.create().encodeInto(JSON.stringify({ address, secret: 'old-secret' })))
    }
  }
}

test('migrates legacy once and isolates same-address profile secrets across switches and restart', async () => {
  const mock = platformMock()
  mock.writeLegacy()
  let store = mock.open()
  assert.equal(store.activeId(), 'legacy')
  assert.equal(store.scopeRevision('legacy'), '')
  assert.equal(await store.secret('legacy', endpoint), 'old-secret')
  const created = await store.save(draft, 'new-secret')
  assert.equal(store.activeId(), created.id)
  assert.equal(await store.secret(created.id, endpoint), 'new-secret')
  assert.equal(await store.secret(created.id, 'https://other.example.com/v1'), '')
  const blank = await store.save({ ...draft, name: '无密钥' }, '')
  assert.equal(await store.secret(blank.id, endpoint), '')
  const revision = store.scopeRevision(created.id)
  await store.save({ ...created, name: '已改名' }, '')
  assert.equal(store.activeId(), blank.id)
  assert.equal(store.scopeRevision(created.id), revision)
  await store.save({ ...created, name: '已改名' }, '', true)
  assert.equal(store.activeId(), created.id)
  store.select(blank.id)
  assert.equal(store.activeId(), blank.id)
  store.select(created.id)
  assert.doesNotMatch([...mock.disk.values()].join(''), /old-secret|new-secret/)
  store = mock.restart()
  assert.equal(store.active().name, '已改名')
  assert.equal(await store.secret(created.id, endpoint), 'new-secret')
  await store.remove('legacy')
  await store.remove(created.id)
  assert.equal(store.activeId(), blank.id)
  await store.remove(blank.id)
  assert.equal(mock.assets.size, 0)
  store = mock.restart()
  assert.deepEqual(store.list(), [])
  assert.equal(store.activeId(), '')
})

test('service changes and key removal retire the old credential, HTTP rejects keys', async () => {
  const mock = platformMock()
  const store = mock.open()
  const saved = await store.save(draft, 'original-secret')
  const previousRevision = store.scopeRevision(saved.id)
  const other = 'https://other.example.com/v1'
  await store.save({ ...saved, address: other }, '')
  assert.notEqual(store.scopeRevision(saved.id), previousRevision)
  assert.equal(await store.secret(saved.id, endpoint), '')
  assert.equal(await store.secret(saved.id, other), '')
  assert.equal(mock.assets.size, 0)
  await store.save(saved, 'replacement-secret')
  assert.equal(await store.secret(saved.id, endpoint), 'replacement-secret')
  const replacementRevision = store.scopeRevision(saved.id)
  await store.clearKey(saved.id)
  assert.notEqual(store.scopeRevision(saved.id), replacementRevision)
  assert.equal(await store.secret(saved.id, endpoint), '')
  assert.equal(mock.assets.size, 0)
  await assert.rejects(store.save({ ...saved, address: 'http://127.0.0.1:11434/v1' }, 'unsafe'), /HTTP/)
  assert.equal(store.active().address, endpoint)
})

test('failed commit restores the previous configuration and discards the staged Asset', async () => {
  const mock = platformMock()
  mock.writeLegacy('https://other.example.com/v1')
  let store = mock.open()
  assert.equal(await store.secret('legacy', endpoint), '')
  const saved = await store.save(draft, 'saved-secret')
  const revision = store.scopeRevision(saved.id)
  mock.faults.flush = true
  await assert.rejects(store.save({ ...saved, name: '未保存' }, 'staged-secret'), /无法保存/)
  await assert.rejects(store.remove(saved.id), /无法保存/)
  assert.equal(store.active().name, saved.name)
  assert.equal(mock.assets.size, 2)
  mock.faults.flush = false
  store = mock.restart()
  assert.equal(store.scopeRevision(saved.id), revision)
  assert.equal(await store.secret(saved.id, endpoint), 'saved-secret')
})

test('retired credentials remain unaddressable during deferred Asset cleanup', async () => {
  const mock = platformMock()
  mock.writeLegacy()
  const store = mock.open()
  mock.faults.remove = true
  await store.remove('legacy')
  assert.equal(mock.assets.size, 1)
  assert.equal(await store.secret('legacy', endpoint), '')
  mock.faults.remove = false
  const restarted = mock.restart()
  const saved = await restarted.save(draft, '')
  assert.equal(await restarted.secret(saved.id, endpoint), '')
  assert.equal(mock.assets.size, 0)
})
