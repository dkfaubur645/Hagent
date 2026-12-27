import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { util } from '@kit.ArkTS'
import { Vault, validateEndpoint, validateSearchTemplate } from '../network/Network'

export interface ModelProfile {
  id: string
  name: string
  address: string
  model: string
  search: string
  chatOnly: boolean
}

export interface LegacyProfile {
  address: string
  model: string
  search: string
  chatOnly?: boolean
}

interface ProfileEntry {
  profile: ModelProfile
  credential: string
  scopeRevision: string
}

interface RetiredCredential {
  id: string
  revision: string
}

interface ProfileState {
  activeId: string
  entries: ProfileEntry[]
  retired: RetiredCredential[]
}

interface StoredCredential {
  id?: string
  address: string
  secret: string
}

export const LEGACY_PROFILE_ID = 'legacy'
const STORE = 'hagent_model_profiles'
const STATE_KEY = 'profiles_v1'

function copyProfile(profile: ModelProfile): ModelProfile {
  return {
    id: profile.id, name: profile.name, address: profile.address,
    model: profile.model, search: profile.search, chatOnly: profile.chatOnly
  }
}

function normalizeAddress(address: string): string {
  return address.trim().replace(/\/+$/, '')
}

export class ProfileStore {
  private prefs: preferences.Preferences
  private state: ProfileState
  private writing: boolean = false

  private constructor(prefs: preferences.Preferences, state: ProfileState) {
    this.prefs = prefs
    this.state = state
  }

  static open(context: common.UIAbilityContext, legacy?: LegacyProfile): ProfileStore {
    const prefs = preferences.getPreferencesSync(context, { name: STORE })
    const saved = prefs.getSync(STATE_KEY, '')
    if (typeof saved !== 'string') throw new Error('模型配置数据无效')
    if (saved) {
      const state = JSON.parse(saved) as ProfileState
      if (!state || !Array.isArray(state.entries) || !Array.isArray(state.retired) || typeof state.activeId !== 'string') {
        throw new Error('模型配置数据无效')
      }
      return new ProfileStore(prefs, state)
    }

    const state: ProfileState = { activeId: '', entries: [], retired: [] }
    const store = new ProfileStore(prefs, state)
    if (!legacy || !legacy.model.trim()) return store
    const profile: ModelProfile = {
      id: LEGACY_PROFILE_ID, name: Array.from(legacy.model.trim()).slice(0, 60).join(''),
      address: normalizeAddress(legacy.address), model: legacy.model, search: legacy.search, chatOnly: legacy.chatOnly ?? false
    }
    store.commit({
      activeId: LEGACY_PROFILE_ID,
      entries: [{ profile: profile, credential: LEGACY_PROFILE_ID, scopeRevision: '' }],
      retired: []
    })
    return store
  }

  list(): ModelProfile[] {
    return this.state.entries.map((entry: ProfileEntry): ModelProfile => copyProfile(entry.profile))
  }

  activeId(): string {
    return this.state.activeId
  }

  active(): ModelProfile | undefined {
    const entry = this.find(this.state.activeId)
    return entry ? copyProfile(entry.profile) : undefined
  }

  scopeRevision(id: string): string {
    return this.find(id)?.scopeRevision ?? ''
  }

  private find(id: string): ProfileEntry | undefined {
    return this.state.entries.find((entry: ProfileEntry): boolean => entry.profile.id === id)
  }

  private commit(state: ProfileState): void {
    const previous = this.prefs.getSync(STATE_KEY, '')
    try {
      this.prefs.putSync(STATE_KEY, JSON.stringify(state))
      this.prefs.flushSync()
    } catch (_) {
      this.prefs.putSync(STATE_KEY, previous)
      throw new Error('无法保存模型配置')
    }
    this.state = state
  }

  private ensureIdle(): void {
    if (this.writing) throw new Error('模型配置正在保存')
  }

  select(id: string): void {
    this.ensureIdle()
    if (!this.find(id)) throw new Error('模型配置不存在')
    if (id === this.state.activeId) return
    this.commit({ activeId: id, entries: this.state.entries, retired: this.state.retired })
  }

  async secret(id: string, address: string): Promise<string> {
    const endpoint = normalizeAddress(address)
    const entry = this.find(id)
    if (!entry?.credential || entry.profile.address !== endpoint || !endpoint.startsWith('https://')) return ''
    const saved = await Vault.load(id, entry.credential)
    const current = this.find(id)
    if (!saved || current?.credential !== entry.credential || current.profile.address !== endpoint) return ''
    const credential = JSON.parse(saved) as StoredCredential
    const expectedId = entry.credential === LEGACY_PROFILE_ID && id === LEGACY_PROFILE_ID ? undefined : id
    if (credential.id !== expectedId || credential.address !== endpoint || typeof credential.secret !== 'string') return ''
    return credential.secret
  }

  async save(input: ModelProfile, key: string, activate: boolean = false): Promise<ModelProfile> {
    this.ensureIdle()
    this.writing = true
    try {
      const previous = this.find(input.id)
      if (input.id && !previous) throw new Error('模型配置不存在')
      const profile = copyProfile(input)
      profile.id = input.id || util.generateRandomUUID()
      profile.address = normalizeAddress(input.address)
      profile.model = input.model.trim()
      profile.name = input.name.trim()
      profile.search = input.search.trim()
      if (!profile.model || profile.model.length > 150) throw new Error('请输入有效的模型 ID')
      if (!profile.name || Array.from(profile.name).length > 60) throw new Error('请输入 1 至 60 字的配置名称')
      validateEndpoint(profile.address)
      validateSearchTemplate(profile.search)
      if (key && !profile.address.startsWith('https://')) throw new Error('局域网 HTTP 模型请留空密钥')
      if (/[\r\n]/.test(key)) throw new Error('密钥中不能包含换行')

      const keepKey = previous?.profile.address === profile.address
      const newCredential = key ? util.generateRandomUUID() : ''
      const credential = newCredential || (keepKey ? previous?.credential ?? '' : '')
      const scopeRevision = newCredential || (keepKey ? previous?.scopeRevision ?? '' : util.generateRandomUUID())
      const entry: ProfileEntry = { profile: profile, credential: credential, scopeRevision: scopeRevision }
      const entries = this.state.entries.map((item: ProfileEntry): ProfileEntry => item.profile.id === profile.id ? entry : item)
      if (!previous) entries.push(entry)
      const retired = this.state.retired.slice()
      if (previous?.credential && previous.credential !== credential) {
        retired.push({ id: profile.id, revision: previous.credential })
      }
      if (newCredential) {
        const value: StoredCredential = { id: profile.id, address: profile.address, secret: key }
        await Vault.save(JSON.stringify(value), profile.id, newCredential)
      }
      try {
        this.commit({ activeId: activate || !previous ? profile.id : this.state.activeId, entries: entries, retired: retired })
      } catch (_) {
        if (newCredential) await Vault.clear(profile.id, newCredential)
        throw new Error('无法保存模型配置')
      }
      await this.removeRetired()
      return copyProfile(profile)
    } finally {
      this.writing = false
    }
  }

  async remove(id: string): Promise<void> {
    this.ensureIdle()
    this.writing = true
    try {
      const entry = this.find(id)
      if (!entry) throw new Error('模型配置不存在')
      const entries = this.state.entries.filter((item: ProfileEntry): boolean => item.profile.id !== id)
      const activeId = id === this.state.activeId ? entries[0]?.profile.id ?? '' : this.state.activeId
      this.commit({ activeId: activeId, entries: entries, retired: this.retire(entry) })
      await this.removeRetired()
    } finally {
      this.writing = false
    }
  }

  async clearKey(id: string): Promise<void> {
    this.ensureIdle()
    this.writing = true
    try {
      const entry = this.find(id)
      if (!entry) throw new Error('模型配置不存在')
      if (!entry.credential) {
        await this.removeRetired()
        return
      }
      const replacement: ProfileEntry = { profile: entry.profile, credential: '', scopeRevision: util.generateRandomUUID() }
      const entries = this.state.entries.map((item: ProfileEntry): ProfileEntry => item.profile.id === id ? replacement : item)
      this.commit({ activeId: this.state.activeId, entries: entries, retired: this.retire(entry) })
      await this.removeRetired()
    } finally {
      this.writing = false
    }
  }

  private retire(entry: ProfileEntry): RetiredCredential[] {
    const retired = this.state.retired.slice()
    if (entry.credential) retired.push({ id: entry.profile.id, revision: entry.credential })
    return retired
  }

  private async removeRetired(): Promise<void> {
    const pending: RetiredCredential[] = []
    for (const key of this.state.retired) {
      try {
        await Vault.clear(key.id, key.revision)
      } catch (_) {
        pending.push(key)
      }
    }
    if (pending.length === this.state.retired.length) return
    try {
      this.commit({ activeId: this.state.activeId, entries: this.state.entries, retired: pending })
    } catch (_) {
      // The existing retirement list is safe to retry when preferences are available.
    }
  }
}
