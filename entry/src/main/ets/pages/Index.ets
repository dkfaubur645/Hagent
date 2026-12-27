import { Agent, ApprovalDecision, CancelToken, AgentEvent, Turn, Tool, Transport } from '../core/Agent'
import { Workspace } from '../files/Workspace'
import { listModels, probeModel, ModelTransport, validateEndpoint, validateSearchTemplate, webTools } from '../network/Network'
import { History, Summary, Settings, SearchHit, TodoItem } from '../platform/History'
import { LegacyProfile, ModelProfile, ProfileStore, LEGACY_PROFILE_ID } from '../platform/Profiles'
import { ProfilePicker } from '../components/ProfilePicker'
import { OfflineExample } from '../platform/Offline'
import { common } from '@kit.AbilityKit'
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit'
import { AppearanceMode, readAppearance, saveAppearance } from '../platform/Appearance'
import { MarkdownMessage } from '../components/MarkdownMessage'
import { canRegenerate, regenerationHistory } from '../platform/Regeneration'
import { presentMessage, displayFileName, modelMessage, copyMessage, composerHeight, editAttachments } from '../components/ChatPresentation'
import { BackState, backAction, ownsMobileScope, mobilePrompt, toolLabel, appendPhoneText } from '../platform/Navigation'
import { AgentHome } from '../components/AgentHome'
import { editCalendar, listenPhoneInput, PhoneInput, pickText, shareText, speakText, stopSpeaking,
  unlistenPhoneInput } from '../platform/PhoneBridge'
import { beginBackgroundKeepalive, encodeImageUriForVision, endBackgroundKeepalive, openTodoReminderInCalendar,
  pickVisionImage, recognizeImageUri, startVoiceInput, stopVoiceInput, VisionImageData } from '../platform/ExtendedBridge'
import { syncTodoWidgets } from '../platform/FormSync'
import { ContinuationPayload, ContinuationTurn, encodeContinuationPayload, matchContinuationProfile, registerContinuationSource,
  unregisterContinuationSource } from '../platform/Continuation'
import { BundleFile, packHagentBundle, unpackHagentBundle } from '../files/Office'
import { fileIo } from '@kit.CoreFileKit'
import { PHONE_TEXT_LIMIT } from '../platform/PhoneInput'
import { mobileTools, mobilePreview, TodoSnapshot } from '../platform/MobileTools'
import { IntakePanel, SkillPanel, TodoPanel } from '../components/PhonePanels'
import { DeviceCapabilities, FormFactor, normalizeFormFactor, resolveDeviceCapabilities } from '../platform/DeviceProfile'
import { buildApprovalDiff, CanvasDiffView, parseApprovalTable, parseWorkspaceListing,
  UsageStats, WorkspaceEntryItem } from '../platform/CanvasModel'
import { ApprovalCard } from '../components/ApprovalCard'
import { DesktopCanvas } from '../components/DesktopCanvas'
import { MessageActionsSheet, OcrConfirmSheet, ProfileChangeSheet, QuickToolsSheet, ShareRecoverySheet,
  TaskManageSheet } from '../components/ActionSheets'
import { SettingsOverlay } from '../components/SettingsOverlay'
import { KeyboardAvoidMode } from '@kit.ArkUI'

interface ApprovalArguments {
  path?: string
  url?: string
  query?: string
  content?: string
  oldText?: string
  newText?: string
  title?: string
  paragraphs?: string[]
  sheetName?: string
  rows?: Object[]
}

interface FileArg {
  path?: string
}

interface PreservedDraft {
  text: string
  attachments: string[]
  workspace: Workspace
}

interface SnippetParts {
  before: string
  match: string
  after: string
}

interface UsagePayload {
  prompt_tokens?: number
  completion_tokens?: number
}

const ACCENT = $r('app.color.theme_accent')
const INK = $r('app.color.theme_ink')
const MUTED = $r('app.color.theme_muted')
const SURFACE = $r('app.color.theme_surface')
const LINE = $r('app.color.theme_line')
const CANVAS = $r('app.color.theme_canvas')
const PRIMARY = $r('app.color.theme_primary')
const ON_PRIMARY = $r('app.color.theme_on_primary')
const PLACEHOLDER = $r('app.color.theme_placeholder')

@ComponentV2
struct PageIconButton {
  @Param glyph: Resource = $r('app.media.ha_more')
  @Param label: string = ''
  @Param available: boolean = true
  @Param main: boolean = false
  @Event onActivate: () => void = () => {}

  build() {
    Button({ type: ButtonType.Circle }) {
      Image(this.glyph).width(24).height(24).fillColor(this.main ? ON_PRIMARY : INK)
        .objectFit(ImageFit.Contain).accessibilityLevel('no')
    }.width(44).height(44).padding(0)
      .backgroundColor(this.main ? PRIMARY : Color.Transparent).enabled(this.available)
      .accessibilityText(this.label).onClick(() => this.onActivate())
  }
}

@ComponentV2
struct PageMenuButton {
  @Param glyph: Resource = $r('app.media.ha_more')
  @Param label: string = ''
  @Param available: boolean = true
  @Param main: boolean = false
  @Event onActivate: () => void = () => {}

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Image(this.glyph).width(21).height(21).fillColor(this.main ? ON_PRIMARY : ACCENT).accessibilityLevel('no')
        Text(this.label).fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.main ? ON_PRIMARY : INK)
          .layoutWeight(1)
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 44 }).borderRadius(12)
      .backgroundColor(this.main ? PRIMARY : SURFACE).enabled(this.available).onClick(() => this.onActivate())
  }
}

@ComponentV2
struct PageTextButton {
  @Param label: string = ''
  @Param available: boolean = true
  @Param main: boolean = false
  @Param mobile: boolean = false
  @Param subtle: boolean = false
  @Event onActivate: () => void = () => {}

  build() {
    Button(this.label, { type: ButtonType.Normal })
      .fontSize(this.subtle ? 13 : 14).fontWeight(FontWeight.Medium)
      .height(this.mobile ? 44 : this.subtle ? 36 : 38).borderRadius(10)
      .padding({ left: this.subtle ? 9 : 15, right: this.subtle ? 9 : 15 })
      .backgroundColor(this.main ? PRIMARY : this.subtle ? Color.Transparent : $r('app.color.theme_surface_hover'))
      .fontColor(this.main ? ON_PRIMARY : this.subtle ? MUTED : ACCENT).enabled(this.available)
      .onClick(() => this.onActivate())
  }
}

@Entry
@ComponentV2
struct Index {
  private workspace: Workspace = new Workspace()
  private history?: History
  private profilesStore?: ProfileStore
  private searchRevision: number = 0
  private searchTimer: number = -1
  private matchRevision: number = 0
  private token?: CancelToken
  private reply?: (decision: ApprovalDecision) => void
  private scroll: Scroller = new Scroller()
  private preservedDrafts: Map<number, PreservedDraft> = new Map()
  private lastTaskId: number = 0
  private formFactor: FormFactor = normalizeFormFactor(deviceInfo.deviceType)
  private reasoningBuffer: string = ''
  @Local scope: string = ''
  @Local messageActionIndex: number = -1
  @Local speakingIndex: number = -1
  @Local todoInitialText: string = ''
  @Local todoItems: TodoItem[] = []
  @Local todoRemaining: number = 0
  @Local todoLoadError: string = ''
  @Local phoneInputs: PhoneInput[] = []
  @Local phoneInboxFull: boolean = false
  @Local phoneStatus: string = ''
  @Local shareRecoveryText: string = ''
  @Local shareRecoveryMessage: string = ''
  @Local intakeInput?: PhoneInput
  @Local intakeError: string = ''
  private intakeRetryText: string = ''
  private utilitySources: Map<string, string> = new Map()
  private todoRevision: number = 0
  private speechRevision: number = 0
  @Local heightVp: number = 800
  @Local activeId: number = 0
  @Local artifact: string = ''
  @Local artifactText: string = ''
  @Local confirmClear: boolean = false
  private buffer: string = ''
  private timer: number = -1
  private auditQueue: Promise<void> = Promise.resolve()
  @Local sessions: Summary[] = []
  @Local turns: Turn[] = []
  @Local steps: string[] = []
  @Local draft: string = ''
  @Local stream: string = ''
  @Local title: string = '新任务'
  @Local tip: string = ''
  @Local query: string = ''
  @Local searchHits: SearchHit[] = []
  @Local searchPending: boolean = false
  @Local searchFailed: boolean = false
  @Local matchingIndex: number = -1
  @Local ready: boolean = false
  @Local busy: boolean = false
  @Local running: boolean = false
  @Local pending: string = ''
  @Local preview: string = ''
  @Local panel: string = ''
  @Local widthVp: number = 1200
  @Local folder: string = ''
  @Local configured: string = ''
  @Local chatOnly: boolean = false
  @Local editChatOnly: boolean = false
  @Local endpoint: string = ''
  @Local template: string = ''
  @Local editUrl: string = ''
  @Local editModel: string = ''
  @Local editSearch: string = ''
  @Local editKey: string = ''
  @Local profiles: ModelProfile[] = []
  @Local profileId: string = ''
  @Local profileName: string = ''
  @Local profileRevision: string = ''
  @Local profileSource: string = ''
  @Local profileChangeTarget?: ModelProfile
  @Local profileCanContinue: boolean = false
  @Local editProfileId: string = ''
  @Local editName: string = ''
  @Local originalName: string = ''
  @Local originalUrl: string = ''
  @Local originalModel: string = ''
  @Local originalSearch: string = ''
  @Local originalChatOnly: boolean = false
  @Local confirmProfileDelete: boolean = false
  @Local settingsTip: string = ''
  @Local modelChoices: string[] = []
  @Local modelFilter: string = ''
  @Local credentialSaved: boolean = false
  @Local offline: boolean = false
  @Local mobile: boolean = deviceInfo.deviceType === 'phone'
  @Local attachments: string[] = []
  @Local settingsSource: string = ''
  @Local previewSource: string = ''
  @Local discardSettings: boolean = false
  @Local testing: boolean = false
  @Local discardDraft: boolean = false
  @Local following: boolean = true
  @Local regenerating: number = -1
  @Local viewedVersions: number[] = []
  @Local editIndex: number = -1
  @Local editMessage: string = ''
  @Local editAttachments: string[] = []
  @Local taskAction: string = ''
  @Local taskActionId: number = 0
  @Local taskActionTitle: string = ''
  @Local taskName: string = ''
  @Local taskActionTip: string = ''
  @Local taskDeleted: boolean = false
  @Local taskPinned: boolean = false

  @Local appearance: AppearanceMode = 'system'
  @Local appearanceTip: string = ''
  @Local canvasTab: string = 'canvas'
  @Local workspaceDir: string = '.'
  @Local workspaceEntries: WorkspaceEntryItem[] = []
  @Local projectGuide: string = ''
  @Local pendingDiff?: CanvasDiffView = undefined
  @Local pendingTable: string[][] = []
  @Local taskUsage: UsageStats = { promptTokens: 0, completionTokens: 0, calls: 0 }
  @Local reasoningStream: string = ''
  @Local lastReasoning: string = ''
  @Local showReasoning: boolean = false
  @Local visionImages: VisionImageData[] = []
  @Local sharedImageUri: string = ''
  @Local voiceListening: boolean = false
  private voiceBaseDraft: string = ''

  private capabilities(): DeviceCapabilities {
    return resolveDeviceCapabilities(this.formFactor, this.widthVp, this.workspace.uri)
  }

  private usesSandbox(): boolean {
    return this.capabilities().usesSessionSandbox
  }

  aboutToAppear(): void {
    try {
      this.appearance = readAppearance(this.context())
    } catch (_) {
      this.appearanceTip = '无法读取外观偏好。'
    }
    if (this.mobile || this.formFactor === 'tablet') {
      try { this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE_WITH_CARET) } catch (_) {}
      listenPhoneInput((input: PhoneInput) => this.enqueuePhoneInput(input))
    }
    registerContinuationSource(
      () => this.captureContinuation(),
      (payload: ContinuationPayload) => { void this.applyContinuation(payload) }
    )
    this.init()
  }

  private selectAppearance(mode: AppearanceMode): void {
    try {
      saveAppearance(this.context(), mode)
      this.appearance = mode
      this.appearanceTip = ''
    } catch (_) {
      this.appearanceTip = '无法保存外观偏好，请重试。'
    }
  }
  aboutToDisappear(): void {
    unregisterContinuationSource()
    if (this.mobile || this.formFactor === 'tablet') unlistenPhoneInput()
    void stopVoiceInput(true)
    endBackgroundKeepalive()
    this.stopReading()
    this.stop()
    this.searchRevision++
    if (this.searchTimer >= 0) clearTimeout(this.searchTimer)
    this.matchRevision++
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private async init(): Promise<void> {
    try {
      const history = await History.open(this.context())
      this.history = history
      const config = history.config()
      const legacy: LegacyProfile = { address: config.address, model: config.model, search: config.search, chatOnly: config.chatOnly }
      this.profilesStore = ProfileStore.open(this.context(), legacy)
      this.readProfiles()
      this.sessions = await history.list()
      if (!this.mobile && config.uri) {
        await this.workspace.restore(config.uri)
        if (!this.workspace.uri) this.tip = '上次目录授权已失效，请重新选择工作区。'
        this.showFolder()
        if (this.workspace.uri) await this.refreshWorkspaceInspector('.')
      }
      this.ready = true
      this.refreshTodos()
      if (this.mobile || this.formFactor === 'tablet') {
        this.offerIdlePhoneInput()
      }
    } catch (_) { this.tip = '本地数据初始化失败。请检查可用存储空间后重新启动。' }
  }

  private async refreshWorkspaceInspector(dir: string = '.'): Promise<void> {
    if (!this.workspace.uri) {
      this.workspaceDir = '.'
      this.workspaceEntries = []
      this.projectGuide = ''
      return
    }
    const tools = this.workspace.tools()
    const listTool = tools.find((t: Tool) => t.name === 'list_dir')
    const readTool = tools.find((t: Tool) => t.name === 'read_file')
    if (!listTool) return
    try {
      const raw = await listTool.run(JSON.stringify({ path: dir }), new CancelToken())
      const entries = parseWorkspaceListing(raw, dir)
      this.workspaceDir = dir
      this.workspaceEntries = entries
      if (dir === '.' && this.workspace.uri.startsWith('file://') && readTool) {
        const agentsEntry = entries.find((item: WorkspaceEntryItem) =>
          !item.isDirectory && item.name.toLowerCase() === 'agents.md')
        if (agentsEntry) {
          const guide = await readTool.run(JSON.stringify({ path: agentsEntry.relativePath, limit: 6000 }), new CancelToken())
          this.projectGuide = guide.trim()
        } else {
          this.projectGuide = ''
        }
      }
    } catch (_) {
      this.workspaceEntries = []
    }
  }

  private async openCanvasFile(relativePath: string): Promise<void> {
    if (this.busy || !this.workspace.uri) return
    const read = this.workspace.tools().find((tool: Tool) => tool.name === 'read_file')
    if (!read) return
    this.busy = true
    this.artifact = relativePath
    this.artifactText = '正在读取…'
    if (this.capabilities().supportsSplitCanvas) {
      this.canvasTab = 'canvas'
      if (this.panel === 'log' || this.panel === 'preview') this.panel = ''
    } else {
      this.previewSource = this.panel
      this.panel = 'preview'
    }
    try {
      const data = await read.run(JSON.stringify({ path: relativePath, limit: 15000 }), new CancelToken())
      this.artifactText = data || '文件内容为空。'
    } catch (_) {
      this.artifactText = '无法读取。请确认文件仍存在且不超过 2 MB。'
    } finally {
      this.busy = false
    }
  }

  private insertFileReference(relativePath: string): void {
    if (this.running || this.busy || !relativePath) return
    const ref = ' `' + relativePath + '` '
    if (this.draft.length + ref.length <= PHONE_TEXT_LIMIT) {
      this.draft = (this.draft ? this.draft.replace(/\s+$/, '') + ref : '请结合文件 `' + relativePath + '` ')
      this.tip = '已将文件路径插入草稿'
    }
  }

  private showFolder(): void {
    const uri = this.workspace.uri
    if (uri.startsWith('mobile:')) { this.folder = '会话沙箱文件'; return }
    if (this.mobile) { this.folder = uri ? '任务文件' : ''; return }
    this.folder = uri ? decodeURIComponent(uri.slice(uri.lastIndexOf('/') + 1)) +
      (this.workspace.persistent ? '' : ' · 本次') : ''
  }

  private async choose(): Promise<void> {
    if (this.mobile || !this.ready || this.busy || this.running || !this.history) return
    this.busy = true
    try {
      const next = new Workspace()
      await next.choose(this.context())
      if (!next.uri) return
      const config: Settings = this.history.config()
      config.uri = next.persistent ? next.uri : ''
      await this.history.save(config)
      let revoked = true
      if (this.workspace.uri && this.workspace.uri.startsWith('file://') && this.workspace.uri !== next.uri) {
        try { await this.workspace.release() } catch (_) { revoked = false }
      }
      this.workspace = next
      this.showFolder()
      this.fresh(true)
      await this.refreshWorkspaceInspector('.')
      if (this.capabilities().supportsSplitCanvas) this.canvasTab = 'files'
      this.tip = next.persistent ? '工作区已连接。' : '当前为临时授权，重启后请重新选择。'
      if (!revoked) this.tip = '已切换目录，旧目录的持久权限未能撤销。'
    } catch (_) { this.tip = '未能连接目录，请选择有读写权限的本地文件夹。' }
    finally { this.busy = false }
  }

  private async disconnect(): Promise<void> {
    if (this.busy || this.running || !this.history) return
    this.busy = true
    try {
      await this.workspace.release()
      this.workspaceDir = '.'
      this.workspaceEntries = []
      this.projectGuide = ''
      this.showFolder()
      this.fresh()
      const config = this.history.config()
      config.uri = ''
      await this.history.save(config)
      this.tip = '已断开工作区。'
    } catch (_) { this.tip = '未能完整撤销授权，请检查系统权限。' }
    finally { this.busy = false }
  }

  private async clearTasks(): Promise<void> {
    if (!this.confirmClear || !this.history || this.busy || this.running) return
    this.busy = true
    try {
      if (this.mobile || this.formFactor === 'tablet') await Workspace.clearMobile(this.context())
      await this.history.clearTasks()
      this.preservedDrafts.clear()
      this.sessions = []
      this.setQuery('')
      this.editKey = ''
      this.fresh()
      this.tip = this.usesSandbox() ? '已清除所有本地会话及其文件副本。' : '已清除本地会话与执行记录，工作区文件已保留。'
    } catch (_) { this.settingsTip = '清除失败，请稍后重试。' }
    finally { this.busy = false; this.confirmClear = false }
  }

  private readProfiles(): void {
    const store = this.profilesStore
    if (!store) return
    this.profiles = store.list()
    const active = store.active()
    this.profileId = active?.id ?? ''
    this.profileName = active?.name ?? ''
    this.profileRevision = store.scopeRevision(this.profileId)
    this.endpoint = active?.address ?? ''
    this.configured = active?.model ?? ''
    this.template = active?.search ?? ''
    this.chatOnly = active?.chatOnly ?? false
  }

  private keyFor(address: string): Promise<string> {
    return this.profilesStore?.secret(this.profileId, address) ?? Promise.resolve('')
  }

  private openProfilePicker(): void {
    if (!this.ready || this.running || this.busy || this.editIndex >= 0) return
    if (!this.profiles.length) { this.settings(); return }
    this.dismissKeyboard()
    this.profileSource = this.panel
    this.panel = 'profiles'
  }

  private canChangeProfile(): boolean {
    if (this.running || this.editIndex >= 0) return false
    if (!this.attachments.length) return true
    const message = '请先发送或移除待发附件，再切换模型配置。'
    if (this.panel === 'settings') this.settingsTip = message
    else {
      this.panel = ''
      this.tip = message
    }
    return false
  }

  private applyProfile(previousScope: string, message: string): void {
    this.readProfiles()
    const nextScope = this.currentScope()
    if (this.scope && this.scope !== nextScope && previousScope !== nextScope && !this.mobile) {
      this.fresh(true)
    }
    this.tip = message
    this.panel = ''
  }

  private async selectProfile(id: string): Promise<void> {
    if (!this.profilesStore || this.busy || this.running || this.editIndex >= 0) return
    if (id === this.profileId) {
      if (this.panel === 'profiles') this.panel = this.profileSource
      return
    }
    const target = this.profiles.find((profile: ModelProfile) => profile.id === id)
    if (!target) return
    if (this.scope && this.scope === this.scopeFor(target, this.workspace)) {
      await this.completeProfileSwitch(target, false)
      return
    }
    if (!this.canChangeProfile()) return
    if (this.mobile && this.scope) {
      this.profileChangeTarget = target
      this.profileCanContinue = !this.offline && this.scope === this.currentScope() && !!this.activeId && !!this.history
      this.panel = 'profile-change'
      return
    }
    await this.completeProfileSwitch(target, false)
  }

  private cancelProfileChange(): void {
    if (this.busy) return
    this.profileChangeTarget = undefined
    this.profileCanContinue = false
    this.panel = 'profiles'
  }

  private async finishProfileChange(continueChat: boolean): Promise<void> {
    const target = this.profileChangeTarget
    if (this.panel !== 'profile-change' || !target || (continueChat && !this.profileCanContinue)) return
    await this.completeProfileSwitch(target, continueChat)
  }

  private async completeProfileSwitch(target: ModelProfile, continueChat: boolean): Promise<void> {
    const store = this.profilesStore
    if (!store || target.id === this.profileId || this.busy || this.running || this.editIndex >= 0) return
    const sourceScope = this.scope
    const id = this.activeId
    const db = this.history
    const matches = !!sourceScope && sourceScope === this.scopeFor(target, this.workspace)
    if (!matches && !this.canChangeProfile()) return
    if (continueChat && (!this.mobile || this.offline || !id || !db || !sourceScope ||
        sourceScope !== this.currentScope() || this.panel !== 'profile-change' ||
        !this.profileCanContinue || this.profileChangeTarget?.id !== target.id)) return
    if (!continueChat && this.mobile && sourceScope && !matches &&
        (this.panel !== 'profile-change' || this.profileChangeTarget?.id !== target.id)) return

    const oldId = store.activeId()
    let workspace = this.workspace
    let targetScope = ''
    let rebound = false
    this.busy = true
    try {
      if (continueChat && db) {
        // A text-only session carries no workspace. Enable the task directory only after approval.
        if (target.chatOnly) {
          workspace = new Workspace()
        } else if (workspace.uri !== 'mobile:' + id) {
          workspace = new Workspace()
          await workspace.openMobile(this.context(), id)
        }
        targetScope = this.scopeFor(target, workspace)
        await db.rebindScope(id, sourceScope, targetScope)
        rebound = true
      }
      store.select(target.id)
      this.readProfiles()
      if (rebound) {
        this.scope = targetScope
        this.workspace = workspace
        this.showFolder()
      } else if (!matches && (sourceScope || (this.mobile && this.chatOnly && this.workspace.uri))) {
        this.fresh(true)
      }
      this.tip = '已切换到' + (store.active()?.name ?? '所选配置') + '。'
    } catch (_) {
      if (rebound && db) {
        try { await db.rebindScope(id, targetScope, sourceScope) }
        catch (_) {
          this.scope = targetScope
          this.workspace = workspace
          this.showFolder()
        }
      }
      try { if (oldId) store.select(oldId) } catch (_) {}
      this.readProfiles()
      this.tip = '模型配置切换失败，请重试。'
    } finally {
      this.profileChangeTarget = undefined
      this.profileCanContinue = false
      this.panel = ''
      this.busy = false
    }
  }


  private matchingProfile(): ModelProfile | undefined {
    return this.profiles.find((profile: ModelProfile) => this.scope === this.scopeFor(profile, this.workspace))
  }

  private async settings(id: string = this.profileId): Promise<void> {
    if (!this.ready || this.running || this.busy || this.editIndex >= 0) return
    this.dismissKeyboard()
    const profile = this.profiles.find((item: ModelProfile) => item.id === id)
    this.editProfileId = profile?.id ?? ''
    this.originalName = this.editName = profile?.name ?? ''
    this.originalModel = this.editModel = profile?.model ?? ''
    this.originalChatOnly = this.editChatOnly = profile?.chatOnly ?? false
    this.originalUrl = this.editUrl = profile?.address ?? ''
    this.originalSearch = this.editSearch = profile?.search ?? ''
    this.editKey = ''
    this.resetModelChoices()
    this.credentialSaved = false
    this.settingsSource = this.panel
    this.panel = 'settings'
    this.discardSettings = false
    this.confirmClear = false
    this.confirmProfileDelete = false
    this.busy = true
    try { this.credentialSaved = !!(await this.profilesStore?.secret(this.editProfileId, this.originalUrl)) }
    catch (_) { this.settingsTip = '密钥存储不可用，请解锁设备后重试。' }
    finally { this.busy = false }
  }

  private async settingsKey(url: string, entered: string): Promise<string> {
    const saved = this.editProfileId ? await this.profilesStore?.secret(this.editProfileId, url) : ''
    const key = entered || saved || ''
    if (/[\r\n]/.test(key)) throw new Error('密钥中不能包含换行。')
    if (url.startsWith('http:') && key) throw new Error('局域网 HTTP 模型请留空密钥。')
    return saved ?? ''
  }

  private resetModelChoices(): void {
    this.modelChoices = []
    this.modelFilter = ''
    this.settingsTip = ''
  }

  private filteredModels(): string[] {
    const term = this.modelFilter.trim().toLowerCase()
    return this.modelChoices.filter((id: string) => id.toLowerCase().includes(term)).slice(0, 60)
  }

  private async fetchModelChoices(): Promise<void> {
    if (this.busy || this.running || this.confirmClear || this.confirmProfileDelete) return
    this.dismissKeyboard()
    const url = this.editUrl.trim().replace(/\/+$/, '')
    const entered = this.editKey.trim()
    const signal = new CancelToken()
    this.token = signal
    this.busy = true
    this.testing = true
    this.resetModelChoices()
    this.settingsTip = '正在向所填服务获取模型列表…'
    try {
      validateEndpoint(url)
      const saved = await this.settingsKey(url, entered)
      signal.check()
      const choices = await listModels(url, entered || saved, signal)
      signal.check()
      this.modelChoices = choices
      this.settingsTip = this.modelChoices.length ?
        '已获取 ' + this.modelChoices.length.toString() + ' 个模型。可从列表选择，也可手动输入。' :
        '服务未提供模型列表，请手动填写模型 ID。'
    } catch (error) {
      this.settingsTip = signal.cancelled ? '已取消获取模型列表。' :
        ((error as Error).message || '无法获取模型列表，请手动填写模型 ID。')
    } finally {
      this.busy = false
      this.testing = false
      this.token = undefined
    }
  }


  private async saveConfig(test: boolean): Promise<void> {
    const store = this.profilesStore
    if (!store || this.busy || this.running || this.editIndex >= 0 || this.confirmClear || this.confirmProfileDelete) return
    const url = this.editUrl.trim().replace(/\/+$/, '')
    const model = this.editModel.trim()
    const search = this.editSearch.trim()
    const name = this.editName.trim() || Array.from(model).slice(0, 60).join('')
    this.busy = true
    try {
      if (!test && (!name || Array.from(name).length > 60)) { this.settingsTip = '请输入 1 至 60 个字符的配置名称。'; return }
      if (!model || model.length > 256 || /[\x00-\x1f\x7f-\x9f\u2028\u2029\u202a-\u202e\u2066-\u2069]/.test(model)) { this.settingsTip = '请输入模型 ID。'; return }
      try { validateEndpoint(url); validateSearchTemplate(search) }
      catch (e) { this.settingsTip = (e as Error).message; return }
      const enteredKey = this.editKey.trim()
      let savedKey: string
      try { savedKey = await this.settingsKey(url, enteredKey) }
      catch (error) { this.settingsTip = (error as Error).message || '暂时无法读取密钥。'; return }
      const key = enteredKey || savedKey
      if (test) {
        this.testing = true
        this.dismissKeyboard()
        this.settingsTip = this.editChatOnly ? '正在测试文本回复…' : '正在测试模型工具调用…'
        const signal = new CancelToken()
        this.token = signal
        this.settingsTip = await probeModel(url, key, model, signal, !this.editChatOnly)
        return
      }
      const changed = this.editProfileId !== this.profileId || url !== this.endpoint || model !== this.configured ||
        search !== this.template || this.editChatOnly !== this.chatOnly || (!!enteredKey && enteredKey !== savedKey)
      if (changed && !this.canChangeProfile()) return
      const previousScope = this.currentScope()
      const profile: ModelProfile = { id: this.editProfileId, name: name, address: url, model: model,
        search: search, chatOnly: this.editChatOnly }
      const saved = await store.save(profile, enteredKey === savedKey ? '' : enteredKey, true)
      this.editKey = ''
      this.applyProfile(previousScope, '已保存并选用' + saved.name + '。')
    } catch (error) {
      this.settingsTip = test ? (this.token?.cancelled ? '测试已取消。' :
        ((error as Error).message || '连接失败，请核对地址、密钥、模型 ID 和网络。')) :
        '保存失败，请检查配置名称、地址、密钥库和本地空间。'
    } finally { this.busy = false; this.testing = false; this.token = undefined }
  }

  private async clearKey(): Promise<void> {
    const store = this.profilesStore
    if (!store || this.busy || !this.editProfileId ||
      (this.editProfileId === this.profileId && !this.canChangeProfile())) return

    const previousScope = this.currentScope()
    this.busy = true
    try {
      await store.clearKey(this.editProfileId)
      this.credentialSaved = false
      this.editKey = ''
      if (this.editProfileId === this.profileId) {
        this.applyProfile(previousScope, '已移除当前配置的密钥。')
        this.settingsTip = this.tip
        this.panel = 'settings'
      } else {
        this.settingsTip = '已从系统密钥存储移除。'
      }
    } catch (_) { this.settingsTip = '移除失败，请稍后重试。' }
    finally { this.busy = false }
  }

  private async deleteProfile(): Promise<void> {
    const store = this.profilesStore
    if (!store || this.busy || !this.confirmProfileDelete || !this.editProfileId ||
      (this.editProfileId === this.profileId && !this.canChangeProfile())) return
    const previousScope = this.currentScope()
    this.busy = true
    try {
      await store.remove(this.editProfileId)
      this.editKey = ''
      this.confirmProfileDelete = false
      this.applyProfile(previousScope, '已删除模型配置。')
    } catch (_) { this.settingsTip = '删除失败，请重试。' }
    finally { this.busy = false }
  }

  private fresh(keepDraft: boolean = false): void {
    if (this.running) return
    this.dismissKeyboard()
    this.stopReading()
    this.cancelEdit()
    this.matchingIndex = -1
    this.matchRevision++
    if (this.mobile || this.workspace.uri.startsWith('mobile:')) {
      this.attachments = []
      this.workspace = new Workspace()
      this.folder = ''
      this.workspaceEntries = []
      this.workspaceDir = '.'
    }
    this.visionImages = []
    this.sharedImageUri = ''
    this.discardDraft = false
    this.activeId = 0
    this.scope = ''
    this.offline = false
    this.artifact = ''
    this.artifactText = ''
    this.pendingDiff = undefined
    this.pendingTable = []
    this.taskUsage = { promptTokens: 0, completionTokens: 0, calls: 0 }
    this.reasoningStream = ''
    this.reasoningBuffer = ''
    this.lastReasoning = ''
    this.showReasoning = false
    this.title = this.mobile ? '新对话' : '新任务'
    this.turns = []
    this.following = true
    this.regenerating = -1
    this.viewedVersions = []
    this.steps = []
    this.stream = ''
    if (!keepDraft) this.draft = ''
    this.tip = ''
    this.panel = ''
  }

  private currentScope(workspace: Workspace = this.workspace): string {
    const profile: ModelProfile = { id: this.profileId, name: this.profileName, address: this.endpoint,
      model: this.configured, search: this.template, chatOnly: this.chatOnly }
    return this.scopeFor(profile, workspace, this.profileRevision)
  }

  private scopeFor(profile: ModelProfile, workspace: Workspace,
    revision: string = this.profilesStore?.scopeRevision(profile.id) ?? ''): string {
    const location = this.mobile && profile.chatOnly ? '' : workspace.uri
    const fields: (string | boolean)[] = [profile.address, profile.model, profile.search, location, profile.chatOnly]
    if (profile.id && (profile.id !== LEGACY_PROFILE_ID || revision)) fields.push(profile.id, revision)
    return JSON.stringify(fields)
  }

  private nextTaskId(): number {
    this.lastTaskId = Math.max(Date.now(), this.lastTaskId + 1, this.activeId + 1)
    while (this.sessions.some((item: Summary) => item.id === this.lastTaskId)) this.lastTaskId++
    return this.lastTaskId
  }

  private setQuery(value: string): void {
    this.query = value
    const revision = ++this.searchRevision
    if (this.searchTimer >= 0) clearTimeout(this.searchTimer)
    this.searchTimer = -1
    this.searchHits = []
    this.searchFailed = false
    this.searchPending = !!value.trim()
    if (this.searchPending) {
      this.searchTimer = setTimeout(() => this.readSearch(value.trim(), revision), 220)
    }
  }

  private async readSearch(query: string, revision: number): Promise<void> {
    this.searchTimer = -1
    try {
      const hits = await this.history?.search(query)
      if (revision === this.searchRevision) this.searchHits = hits ?? []
    } catch (_) {
      if (revision === this.searchRevision) this.searchFailed = true
    } finally {
      if (revision === this.searchRevision) this.searchPending = false
    }
  }

  private refreshSearch(): void {
    if (this.query.trim()) this.setQuery(this.query)
  }

  private showMatch(index: number): void {
    const revision = ++this.matchRevision
    this.matchingIndex = index >= 0 && index < this.turns.length ? index : -1
    if (this.matchingIndex < 0) { this.toBottom(true); return }
    if ((this.viewedVersions[index] ?? -1) >= 0) {
      const views = this.viewedVersions.slice()
      views[index] = -1
      this.viewedVersions = views
    }
    this.following = false
    setTimeout(() => this.scrollToMatch(index, revision, 0), 30)
  }

  private scrollToMatch(index: number, revision: number, attempt: number): void {
    if (this.matchRevision !== revision || this.matchingIndex !== index) return
    try {
      const ui = this.getUIContext()
      const utils = ui.getComponentUtils()
      const message = utils.getRectangleById('transcript-message-' + index.toString())
      const viewport = utils.getRectangleById('transcript-viewport')
      if (message.size.height > 0 && viewport.size.height > 0) {
        const delta = ui.px2vp(message.windowOffset.y - viewport.windowOffset.y)
        const offset = this.scroll.currentOffset().yOffset + delta - 12
        this.scroll.scrollTo({ xOffset: 0, yOffset: Math.max(0, offset) })
        return
      }
    } catch (_) {}
    if (attempt < 8) setTimeout(() => this.scrollToMatch(index, revision, attempt + 1), 40)
  }

  private async openTask(item: Summary, match: number = -1): Promise<void> {
    if (this.running || this.busy || !this.history) return
    if (item.id === this.activeId) {
      this.panel = ''
      if (match >= 0) this.showMatch(match)
      return
    }
    if (!this.canLeaveDraft()) return
    this.busy = true
    try {
      const past = await this.history.load(item.id)
      const usage = await this.history.loadUsage(item.id)
      const preserved = this.preservedDrafts.get(item.id)
      const sessionSandbox = ownsMobileScope(past.scope, item.id)
      const workspace = preserved?.workspace ?? (sessionSandbox ? new Workspace() : this.workspace)
      if ((this.mobile || this.formFactor === 'tablet') && !preserved && sessionSandbox) {
        await workspace.openMobile(this.context(), item.id)
      }
      this.fresh()
      this.activeId = item.id
      this.taskUsage = usage
      if (this.mobile || sessionSandbox) {
        this.workspace = workspace
        this.showFolder()
        if (preserved) {
          this.draft = preserved.text
          this.attachments = preserved.attachments
          this.preservedDrafts.delete(item.id)
        }
        if (workspace.uri) await this.refreshWorkspaceInspector('.')
      } else if (preserved) {
        this.draft = preserved.text
        this.preservedDrafts.delete(item.id)
      }
      this.title = item.title
      this.turns = past.turns
      this.steps = past.steps
      this.scope = past.scope
      this.offline = past.scope.startsWith('offline:')
      if (this.scope !== this.currentScope()) {
        this.tip = this.matchingProfile() ? '此会话使用了另一项模型配置。' :
          (this.offline ? '此会话为离线示例。' : '原模型、密钥或工作区配置已更改，此会话仅供查看。')
      }
      this.showMatch(match)
    } catch (_) { this.tip = '无法打开本地记录。' }
    finally { this.busy = false }
  }

  private openTaskActions(item: Summary): void {
    if (this.busy || this.running || !this.history) return
    this.taskActionId = item.id
    this.taskActionTitle = item.title
    this.taskName = item.title
    this.taskActionTip = ''
    this.taskDeleted = false
    this.taskPinned = item.pinned ?? false
    this.taskAction = 'menu'
  }

  private closeTaskActions(): void {
    if (this.busy) return
    this.taskAction = ''
    this.taskActionId = 0
    this.taskActionTip = ''
  }

  private async renameTask(): Promise<void> {
    const db = this.history
    const title = this.taskName.trim()
    if (!db || this.busy || this.running || this.taskAction !== 'rename' || !this.taskActionId) return
    if (!title || Array.from(title).length > 60) { this.taskActionTip = '请输入 1 至 60 个字符。'; return }
    const id = this.taskActionId
    this.busy = true
    this.taskActionTip = ''
    try {
      await db.rename(id, title)
      this.sessions = this.sessions.map((item: Summary) => item.id === id ? { id: id, title: title, pinned: item.pinned } : item)
      if (id === this.activeId) this.title = title
      this.refreshSearch()
      this.taskAction = ''
    } catch (_) { this.taskActionTip = '重命名失败，请重试。' }
    finally { this.busy = false }
  }

  private async deleteTask(): Promise<void> {
    const db = this.history
    const id = this.taskActionId
    if (!db || this.busy || this.running || this.taskAction !== 'delete' || !id) return
    this.busy = true
    this.taskActionTip = ''
    try {
      if (!this.taskDeleted) {
        await db.deleteTask(id)
        this.taskDeleted = true
        this.sessions = this.sessions.filter((item: Summary) => item.id !== id)
        this.refreshSearch()
        this.preservedDrafts.delete(id)
        if (id === this.activeId) {
          const panel = this.panel
          this.fresh()
          this.panel = panel
        }
      }
      if (this.mobile || this.formFactor === 'tablet') await Workspace.deleteMobileTask(this.context(), id)
      this.taskAction = ''
    } catch (_) {
      this.taskActionTip = this.taskDeleted ? '会话已删除，文件副本清理失败。请重试。' : '删除会话失败，请重试。'
    } finally { this.busy = false }
  }

  private async pinTask(): Promise<void> {
    const db = this.history
    const id = this.taskActionId
    if (!db || this.busy || this.running || this.taskAction !== 'menu' || !id) return
    this.busy = true
    this.taskActionTip = ''
    try {
      await db.setPinned(id, !this.taskPinned)
      this.sessions = await db.list()
      this.refreshSearch()
      this.taskAction = ''
    } catch (_) { this.taskActionTip = '更新置顶状态失败，请重试。' }
    finally { this.busy = false }
  }

  private toBottom(force: boolean = false): void {
    if (force) {
      this.following = true
      this.matchRevision++
      this.matchingIndex = -1
    }
    if (this.following || !this.mobile) setTimeout(() => {
      if (this.following || !this.mobile) this.scroll.scrollEdge(Edge.Bottom)
    }, 25)
  }

  private audit(text: string): void {
    const line = new Date().toTimeString().slice(0, 8) + '   ' + text
    this.steps = this.steps.concat([line])
    const db = this.history
    const id = this.activeId
    if (db) this.auditQueue = this.auditQueue.then(() => db.add(id, 'audit', line)).catch(() => {
      this.tip = '有操作记录未能保存。'
      this.stop()
    })
  }

  private receive(event: AgentEvent): void {
    if (event.type === 'delta' || event.type === 'reasoning') {
      if (event.type === 'delta') this.buffer += event.text
      else this.reasoningBuffer += event.text
      if (this.timer < 0) this.timer = setTimeout(() => {
        this.stream = this.buffer
        this.reasoningStream = this.reasoningBuffer
        this.timer = -1
        this.toBottom()
      }, 32)
    } else if (event.type === 'usage') {
      try {
        const parsed = JSON.parse(event.text) as UsagePayload
        const prompt = Number(parsed.prompt_tokens ?? 0)
        const completion = Number(parsed.completion_tokens ?? 0)
        if (Number.isSafeInteger(prompt) && prompt >= 0 && Number.isSafeInteger(completion) && completion >= 0) {
          this.taskUsage = {
            promptTokens: this.taskUsage.promptTokens + prompt,
            completionTokens: this.taskUsage.completionTokens + completion,
            calls: this.taskUsage.calls + 1
          }
          const db = this.history
          const id = this.activeId
          if (db && id > 0) {
            void db.recordUsage(id, prompt, completion).then((saved: UsageStats) => {
              if (this.activeId === id) this.taskUsage = saved
            }).catch(() => {})
          }
        }
      } catch (_) {}
    } else if (event.type === 'step' || event.type === 'result') {
      this.audit(toolLabel(event.name) + '  ·  ' + (event.type === 'step' ? '开始处理' : event.text))
    }
  }

  private async ask(name: string, args: string): Promise<ApprovalDecision> {
    await this.auditQueue
    if (this.token?.cancelled) return { approved: false }
    let existing = ''
    if (name === 'edit_file' && this.workspace.uri) {
      try {
        const parsed = JSON.parse(args) as FileArg
        const readTool = this.workspace.tools().find((tool: Tool) => tool.name === 'read_file')
        if (parsed.path && readTool) {
          existing = await readTool.run(JSON.stringify({ path: parsed.path, limit: 15000 }), new CancelToken())
        }
      } catch (_) {}
    }
    this.pendingDiff = buildApprovalDiff(name, args, existing)
    this.pendingTable = parseApprovalTable(name, args)
    this.pending = name
    this.preview = mobilePreview(name, args) || this.approvalArguments(name, args)
    if (this.capabilities().supportsSplitCanvas && (this.pendingDiff || this.pendingTable.length > 0)) {
      this.canvasTab = 'canvas'
    }
    return new Promise<ApprovalDecision>((resolve: (decision: ApprovalDecision) => void) => { this.reply = resolve })
  }

  private decide(input: boolean | ApprovalDecision): void {
    const resolve = this.reply
    this.reply = undefined
    const approved = typeof input === 'boolean' ? input : input.approved
    const note = typeof input === 'object' && input.note ? input.note.trim() : ''
    if (resolve) {
      const verdict = approved ? '  ·  允许本次' : (note ? '  ·  退回修改' : '  ·  拒绝')
      this.audit(toolLabel(this.pending) + verdict)
      this.pending = ''
      this.preview = ''
      this.pendingDiff = undefined
      this.pendingTable = []
      this.auditQueue.then(() => resolve({ approved: approved && !this.token?.cancelled, note: note }))
    }
  }

  private stop(): void {
    this.token?.cancel()
    this.decide(false)
  }

  private async send(example: boolean): Promise<void> {
    const db = this.history
    if (!db || this.running || this.busy || !this.ready) return
    const sandboxMode = this.usesSandbox()
    if (example) {
      if (!sandboxMode && !this.folder) { this.tip = '先选择一个工作区，示例会在此创建表格。'; return }
      if (!this.canLeaveDraft()) return
      this.fresh()
    } else if (!this.configured) { this.settings(); return }
    if (this.scope && this.scope !== this.currentScope()) {
      this.tip = this.mobile ? '请新建对话。' : '请新建任务。'
      return
    }
    const message = this.draft.trim() || (this.visionImages.length > 0 ? '请结合所附图片进行分析说明。' : '')
    const prompt = example ? '离线示例 · 创建周计划表格' : mobilePrompt(message, this.attachments)
    if (!example && !message) { this.tip = '请描述如何处理附件或要完成的任务。'; return }
    const attachedVisionUrls = example ? [] : this.visionImages.map((v: VisionImageData) => v.dataUrl)
    if (this.voiceListening) {
      this.voiceListening = false
      void stopVoiceInput(false)
    }
    const signal = new CancelToken()
    this.token = signal
    this.dismissKeyboard()
    this.stopReading()
    this.running = true
    this.setKeepalive(true)
    this.offline = example
    this.tip = ''
    this.discardDraft = false
    this.panel = ''
    this.stream = ''
    this.buffer = ''
    this.reasoningStream = ''
    this.reasoningBuffer = ''
    this.lastReasoning = ''
    this.showReasoning = false
    this.activeId = this.activeId || this.nextTaskId()
    let started = false
    let preparing = false
    let answer = ''
    let role = 'notice'
    try {
      if (this.usesSandbox() && (example || !this.chatOnly)) await this.ensureMobile()
      const nextScope = example ? 'offline:' + this.workspace.uri : this.currentScope()
      const transport: Transport = example ? new OfflineExample(this.usesSandbox()) :
        new ModelTransport(this.endpoint, await this.keyFor(this.endpoint))
      signal.check()
      const tools: Tool[] = example ? [] : this.availableTools()
      if (this.workspace.uri && (example || !this.chatOnly)) {
        for (const tool of this.workspace.tools()) {
          if (example && tool.name !== 'create_xlsx') continue
          tools.push(this.track(tool))
        }
      }
      const agent = new Agent(transport, tools, this.usesSandbox(), this.projectGuide)
      preparing = this.usesSandbox() && this.attachments.length > 0
      await db.begin(this.activeId, prompt, nextScope, preparing)
      this.scope = nextScope
      started = true
      if (preparing) {
        signal.check()
        await this.workspace.commitMobileCopies(this.attachments, async () => {
          signal.check()
          await db.publishPrepared(this.activeId)
        })
        preparing = false
      }
      if (!this.turns.length) this.title = prompt.slice(0, 42)
      const input: Turn = attachedVisionUrls.length > 0
        ? { role: 'user', content: prompt, images: attachedVisionUrls }
        : { role: 'user', content: prompt }
      this.turns = this.turns.concat([input])
      this.draft = ''
      this.attachments = []
      this.visionImages = []
      this.toBottom(true)
      answer = await this.runConversation(agent, signal)
      role = 'assistant'
    } catch (e) {
      const detail = e instanceof Error ? e.message : ''
      answer = preparing ? '未能准备附件，本次未发送，请保留草稿重试。' :
        signal.cancelled ? '任务已停止。已完成的操作仍然保留。' :
        (started ? (detail.startsWith('任务未完成：') ? detail : '任务未完成，请检查模型服务、网络或工具配置。') :
          '启动失败，请检查密钥和本地存储。')
      if (!started) this.tip = answer
    } finally {
      if (this.timer >= 0) clearTimeout(this.timer)
      this.timer = -1
      this.decide(false)
      if (this.reasoningBuffer) this.lastReasoning = this.reasoningBuffer
      this.stream = ''
      this.buffer = ''
      this.reasoningStream = ''
      this.reasoningBuffer = ''
      if (started) {
        const result: Turn = { role: role, content: answer }
        this.turns = this.turns.concat([result])
        try {
          await this.auditQueue
          if (preparing) await db.abortPrepared(this.activeId, answer)
          else await db.finish(this.activeId, role, answer)
          this.sessions = await db.list()
          this.refreshSearch()
        } catch (_) { this.tip = '本轮内容未完整保存。' }
      }
      this.running = false
      this.setKeepalive(false)
      this.token = undefined
      this.toBottom()
    }
  }

  private runConversation(agent: Agent, signal: CancelToken): Promise<string> {
    const recent = this.turns.filter((m: Turn) => m.role !== 'notice').slice(-21).map(modelMessage)
    return agent.run(this.configured, recent, signal, (e: AgentEvent) => this.receive(e),
      (name: string, args: string) => this.ask(name, args))
  }

  private mayEdit(index: number): boolean {
    return this.ready && !this.running && !this.busy && !this.offline &&
      !!this.activeId && !!this.configured && !!this.history && this.scope === this.currentScope() &&
      this.turns[index]?.role === 'user'
  }

  private startEdit(index: number): void {
    if (this.editIndex >= 0 || !this.mayEdit(index)) return
    const message = presentMessage(this.turns[index].content)
    this.editIndex = index
    this.editMessage = message.text
    this.editAttachments = message.files
    this.discardDraft = false
    this.tip = ''
  }

  private cancelEdit(): void {
    this.editIndex = -1
    this.editMessage = ''
    this.editAttachments = []
  }

  private async resendEdit(): Promise<void> {
    const db = this.history
    const index = this.editIndex
    const message = this.editMessage.trim()
    if (!db || !this.mayEdit(index) || !message) return
    this.busy = true
    this.tip = ''
    const sourceId = this.activeId
    const sourceScope = this.scope
    const targetId = this.nextTaskId()
    const sandbox = this.mobile || this.workspace.uri.startsWith('mobile:')
    const workspace = sandbox ? new Workspace() : this.workspace
    const signal = new CancelToken()
    this.token = signal
    const expected = this.turns[index].content
    const prompt = mobilePrompt(message, this.editAttachments)
    const prefix = this.turns.slice(0, index)
    let copied = false
    let started = false
    let role = 'notice'
    let answer = ''
    try {
      const transport = new ModelTransport(this.endpoint, await this.keyFor(this.endpoint))
      if (!this.chatOnly && sandbox) {
        await Workspace.forkMobile(this.context(), sourceId, targetId, editAttachments(this.turns, index))
        copied = true
        await workspace.openMobile(this.context(), targetId)
      }
      const scope = this.currentScope(workspace)
      const tools = this.availableTools()
      if (workspace.uri) {
        for (const tool of workspace.tools()) tools.push(this.track(tool))
      }
      const agent = new Agent(transport, tools, sandbox, this.projectGuide || '')
      signal.check()
      await db.fork(sourceId, targetId, sourceScope, scope, index, expected, prompt)
      started = true
      if (this.draft || this.attachments.length) {
        this.preservedDrafts.set(sourceId, { text: this.draft, attachments: this.attachments, workspace: this.workspace })
      }
      this.activeId = targetId
      this.workspace = workspace
      this.showFolder()
      this.scope = scope
      this.title = Array.from(message).slice(0, 42).join('')
      this.turns = prefix.concat([{ role: 'user', content: prompt }])
      this.steps = []
      this.viewedVersions = []
      this.draft = ''
      this.attachments = []
      this.cancelEdit()
      this.stream = ''
      this.buffer = ''
      this.running = true
      this.busy = false
      this.toBottom(true)
      answer = await this.runConversation(agent, signal)
      role = 'assistant'
    } catch (e) {
      if (started) {
        const detail = e instanceof Error ? e.message : ''
        answer = signal.cancelled ? '任务已停止。已完成的操作仍然保留。' :
          (detail.startsWith('任务未完成：') ? detail : '任务未完成，请检查模型服务、网络或工具配置。')
      } else {
        this.tip = '未能创建新会话，编辑内容已保留。请检查本地存储和密钥后重试。'
        if (copied) {
          try { await Workspace.deleteMobileTask(this.context(), targetId) }
          catch (_) { this.tip = '未能创建新会话，编辑内容已保留。临时附件清理失败。' }
        }
      }
    } finally {
      this.busy = true
      if (this.timer >= 0) clearTimeout(this.timer)
      this.timer = -1
      this.decide(false)
      this.stream = ''
      this.buffer = ''
      if (started) {
        this.turns = this.turns.concat([{ role: role, content: answer }])
        try {
          await this.auditQueue
          await db.finish(targetId, role, answer)
          this.sessions = await db.list()
          this.refreshSearch()
        } catch (_) { this.tip = '本轮内容未完整保存。' }
      }
      this.running = false
      this.busy = false
      this.token = undefined
      if (started) this.toBottom()
    }
  }

  private async copyText(value: string): Promise<void> {
    if (!value) return
    let feedback = '已复制'
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value)
      await pasteboard.getSystemPasteboard().setData(data)
    } catch (_) { feedback = '复制失败，请重试' }
    try { this.getUIContext().getPromptAction().showToast({ message: feedback, duration: 1600 }) }
    catch (_) { this.tip = feedback }
  }

  private mayRegenerate(index: number): boolean {
    return this.editIndex < 0 && !this.running && !this.busy && !this.offline && !!this.configured && !!this.history &&
      this.scope === this.currentScope() && canRegenerate(this.turns, index)
  }

  private async regenerate(index: number): Promise<void> {
    if (!this.mayRegenerate(index) || !this.history) return
    const db = this.history
    const expected = this.turns[index].content
    const id = this.activeId
    const scope = this.scope
    const signal = new CancelToken()
    this.token = signal
    this.running = true
    this.regenerating = index
    this.buffer = ''
    this.stream = ''
    this.tip = ''
    this.following = true
    this.toBottom()
    try {
      const saved = await db.load(id)
      signal.check()
      if (saved.scope !== scope || saved.turns.length !== this.turns.length ||
        !saved.turns.every((turn: Turn, i: number) => turn.role === this.turns[i].role && turn.content === this.turns[i].content)) {
        throw new Error('history mismatch')
      }
      const transport = new ModelTransport(this.endpoint, await this.keyFor(this.endpoint))
      signal.check()
      const tools: Tool[] = []
      if (!this.chatOnly && this.workspace.uri) {
        for (const tool of this.workspace.tools()) {
          if (tool.risk === 'read') tools.push(tool)
        }
      }
      const context = regenerationHistory(this.turns, index).slice(-21).map(modelMessage)
      const agent = new Agent(transport, tools, this.mobile || this.workspace.uri.startsWith('mobile:'), this.projectGuide || '')
      const answer = await agent.run(this.configured, context, signal, (event: AgentEvent) => this.receive(event),
        async () => false)
      signal.check()
      if (!answer.trim()) throw new Error('empty')
      await this.auditQueue
      signal.check()
      const result = await db.regenerate(id, scope, index, expected, answer)
      this.turns = this.turns.map((turn: Turn, current: number) => current === index ? result : turn)
      this.refreshSearch()
    } catch (_) {
      this.tip = signal.cancelled ? '已停止重新生成，原回答已保留。' : '重新生成失败，原回答已保留。'
    } finally {
      if (this.timer >= 0) clearTimeout(this.timer)
      this.timer = -1
      this.stream = ''
      this.buffer = ''
      this.regenerating = -1
      this.running = false
      this.token = undefined
      this.toBottom()
    }
  }

  private selectedVersion(turn: Turn, index: number): number {
    const viewed = this.viewedVersions[index]
    return viewed !== undefined && viewed >= 0 ? viewed : (turn.selected ?? 0)
  }

  private visibleReply(turn: Turn, index: number): string {
    return turn.versions?.[this.selectedVersion(turn, index)] ?? turn.content
  }

  private async switchVersion(index: number, delta: number): Promise<void> {
    if (this.editIndex >= 0 || this.running || this.busy || !this.history) return
    const turn = this.turns[index]
    const versions = turn.versions
    const selected = this.selectedVersion(turn, index) + delta
    if (!versions || selected < 0 || selected >= versions.length) return
    this.busy = true
    try {
      if (!this.offline && this.scope === this.currentScope() && canRegenerate(this.turns, index)) {
        const result = await this.history.selectVersion(this.activeId, this.scope, index, selected)
        this.turns = this.turns.map((item: Turn, current: number) => current === index ? result : item)
        this.refreshSearch()
      } else {
        const views = this.viewedVersions.slice()
        views[index] = selected
        this.viewedVersions = views
      }
    } catch (_) { this.tip = '无法切换回答版本。' }
    finally { this.busy = false }
  }

  private track(tool: Tool): Tool {
    return { name: tool.name, risk: tool.risk, description: tool.description, parameters: tool.parameters,
      run: async (args: string, signal: CancelToken): Promise<string> => {
        const result = await tool.run(args, signal)
        if (tool.risk === 'write') {
          const file = JSON.parse(args) as FileArg
          if (file.path) {
            this.audit((tool.name === 'make_dir' ? '已建目录  ' : '已写入  ') + file.path)
            void this.refreshWorkspaceInspector(this.workspaceDir)
            if (tool.name !== 'make_dir' && this.capabilities().supportsSplitCanvas) {
              this.artifact = file.path
              const readTool = this.workspace.tools().find((t: Tool) => t.name === 'read_file')
              if (readTool) {
                void readTool.run(JSON.stringify({ path: file.path, limit: 15000 }), new CancelToken())
                  .then((content: string) => {
                    if (this.artifact === file.path) {
                      this.artifactText = content || '文件内容为空。'
                      this.canvasTab = 'canvas'
                    }
                  }).catch(() => {})
              }
            }
          }
        }
        return result
      }
    }
  }

  private async previewStep(step: string): Promise<void> {
    const prefix = '   已写入  '
    if (this.busy || this.running || step.indexOf(prefix) !== 8) return
    const sandboxOwned = ownsMobileScope(this.scope, this.activeId)
    if (!this.workspace.uri || (sandboxOwned ? !ownsMobileScope(this.scope, this.activeId) :
      this.scope !== this.currentScope() && this.scope !== 'offline:' + this.workspace.uri)) {
      this.tip = '请先连接原工作区并恢复原配置。'
      this.panel = ''
      return
    }
    const path = step.slice(8 + prefix.length)
    await this.openCanvasFile(path)
  }

  private canLeaveDraft(): boolean {
    if (!this.usesSandbox() || (!this.draft.trim() && !this.attachments.length)) return true
    this.discardDraft = true
    this.panel = ''
    return false
  }

  private newTask(): void {
    if (!this.running && !this.busy && this.canLeaveDraft()) this.fresh()
  }

  private async dropDraft(): Promise<void> {
    if (this.busy || this.running) return
    this.busy = true
    try {
      await this.clearAttachments()
      this.visionImages = []
      this.draft = ''
      this.discardDraft = false
      this.tip = '已清空草稿和待发附件。'
    } catch (_) { this.tip = '未能清空所有附件，请重试。' }
    finally { this.busy = false }
  }

  private async ensureMobile(): Promise<void> {
    if (!this.usesSandbox()) return
    if (!this.activeId) this.activeId = this.nextTaskId()
    if (this.workspace.uri !== 'mobile:' + this.activeId) {
      await this.workspace.openMobile(this.context(), this.activeId)
      this.showFolder()
      await this.refreshWorkspaceInspector('.')
    }
  }

  private async addAttachments(): Promise<void> {
    if (!this.usesSandbox() || this.chatOnly || this.running || this.busy || (this.scope && this.scope !== this.currentScope())) return
    this.busy = true
    try {
      await this.ensureMobile()
      const files = await this.workspace.importMobile(this.context())
      this.attachments = this.attachments.concat(files)
      if (files.length) this.tip = '已添加文件副本，发送后模型可读取。'
    } catch (_) { this.tip = '附件导入失败。每次最多 10 件，每件不超过 2 MiB，支持 TXT、MD/Markdown、CSV、TSV、JSON、DOCX、XLSX、PPTX、PDF。请检查文件格式、大小和可用存储空间。' }
    finally { this.busy = false }
  }

  private async removeAttachment(path: string): Promise<void> {
    if (this.busy || this.running) return
    this.busy = true
    try {
      await this.workspace.removeMobileCopy(path)
      this.attachments = this.attachments.filter((item: string) => item !== path)
    } catch (_) { this.tip = '移除附件失败。' }
    finally { this.busy = false }
  }

  private async clearAttachments(): Promise<void> {
    for (const path of this.attachments) {
      await this.workspace.removeMobileCopy(path)
      this.attachments = this.attachments.filter((item: string) => item !== path)
    }
  }

  private async exportArtifact(): Promise<void> {
    if (!this.workspace.uri.startsWith('mobile:') || this.busy || this.running || !this.artifact) return
    this.busy = true
    try {
      if (await this.workspace.exportMobile(this.context(), this.artifact)) this.artifactText = '已另存到系统文件。\n\n' + this.artifactText
    } catch (_) { this.artifactText = '另存失败。\n\n' + this.artifactText }
    finally { this.busy = false }
  }
  private async exportChat(): Promise<void> {
    if (this.busy || this.running || !this.turns.length) return
    this.busy = true
    try {
      const content = this.turns.map((m: Turn, index: number): string =>
      m.role === 'user' ? '## User\n\n' + copyMessage(m) :
        m.role === 'assistant' ? '## Assistant\n\n' + this.visibleReply(m, index) : '')
        .filter((s: string) => s.length > 0)
        .join('\n\n')
      if (await this.workspace.exportConversation(this.context(), content)) this.tip = '会话已导出'
    } catch (_) { this.tip = '会话导出失败' }
    finally { this.busy = false }
  }

  private editAddress(address: string, model: string): void {
    if (this.editUrl !== address) {
      this.editKey = ''
      this.resetModelChoices()
    }
    this.editUrl = address
    this.editModel = model
    this.settingsTip = ''
  }

  private back(): boolean {
    if (this.shareRecoveryText) { this.closeShareRecovery(false); return true }
    if (this.taskAction) {
      this.closeTaskActions()
      return true
    }
    if (this.panel === 'profiles') { this.panel = this.profileSource; return true }
    if (this.panel === 'profile-change') { this.cancelProfileChange(); return true }
    if (this.panel === 'message-actions') { this.messageActionIndex = -1; this.panel = ''; return true }
    if (this.panel === 'skills' || this.panel === 'quick-tools' || this.panel === 'ocr-confirm' ||
        this.panel === 'todos' || this.panel === 'intake') {
      this.closeUtility()
      return true
    }
    if (this.panel === 'settings' && this.confirmProfileDelete && !this.busy) {
      this.confirmProfileDelete = false
      return true
    }
    if (!this.panel && this.editIndex >= 0) {
      if (!this.busy && !this.running) this.cancelEdit()
      return true
    }
    const state: BackState = {
      panel: this.panel,
      clearConfirm: this.confirmClear,
      discardConfirm: this.discardSettings,
      testing: this.testing,
      busy: this.busy,
      changed: this.editUrl !== this.originalUrl || this.editModel !== this.originalModel ||
        this.editSearch !== this.originalSearch || this.editChatOnly !== this.originalChatOnly ||
        this.editName !== this.originalName || this.editKey.length > 0,
      running: this.running,
      pending: this.pending.length > 0,
      mobileDraft: this.mobile && (this.attachments.length > 0 || this.draft.trim().length > 0)
    }
    const action = backAction(state)
    switch (action) {
      case 'clear-confirm': this.confirmClear = false; break
      case 'discard-confirm': this.discardSettings = false; break
      case 'cancel-test': this.stop(); break
      case 'ask-discard':
        this.discardSettings = true
        break
      case 'settings-source':
        this.editKey = ''
        this.panel = this.settingsSource
        break
      case 'preview-source':
        this.panel = this.previewSource
        this.artifactText = ''
        break
      case 'drawer-close': this.panel = ''; break
      case 'hold':
        if (this.running || this.pending) this.tip = '任务正在执行。请点击停止任务后再返回。'
        break
      case 'hold-draft': this.discardDraft = !this.discardDraft; break
      case 'system': return false
    }
    return true
  }
  onBackPress(): boolean { return this.back() }


  @Builder
  searchSnippet(parts: SnippetParts, role: string) {
    Text() {
      Span(role === 'user' ? '你：' : role === 'assistant' ? 'Hagent：' : role === 'title' ? '标题：' : '通知：')
      Span(parts.before)
      Span(parts.match).fontColor(ACCENT).fontWeight(FontWeight.Bold)
      Span(parts.after)
    }.fontColor(MUTED).fontSize(12).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
  }

  private snippetParts(snippet: string): SnippetParts {
    const text = snippet.replace(/\s+/g, ' ').trim()
    const query = this.query.replace(/\s+/g, ' ').trim()
    const offset = query ? text.replace(/[A-Z]/g, (letter: string) => letter.toLowerCase())
      .indexOf(query.replace(/[A-Z]/g, (letter: string) => letter.toLowerCase())) : -1
    if (offset < 0) return { before: text, match: '', after: '' }
    const match = Array.from(text.slice(offset, offset + query.length))
    const left = Array.from(text.slice(0, offset))
    const limit: number = match.length > 16 ? 3 : 7
    const before = (left.length > limit ? '…' : '') + left.slice(Math.max(0, left.length - limit)).join('')
    const after = match.length > 24 ? '…' : text.slice(offset + query.length)
    return { before: before, match: match.slice(0, 24).join(''), after: after }
  }

  @Builder
  sessionRow(item: Summary, snippet: string, role: string, index: number) {
    Row() {
      Button({ type: ButtonType.Normal }) {
        Column({ space: 3 }) {
          Row({ space: 5 }) {
            if (item.pinned) { Text('置顶').fontSize(10).fontColor(ACCENT).fontWeight(FontWeight.Bold) }
            Text(item.title).layoutWeight(1).fontSize(14).fontColor(INK).maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }.width('100%')
          if (snippet) {
            this.searchSnippet(this.snippetParts(snippet), role)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).constraintSize({ minHeight: 44 }).backgroundColor(Color.Transparent)
        .padding({ left: 10, right: 4, top: 6, bottom: 6 }).enabled(!this.running && !this.busy)
        .onClick(() => this.openTask(item, index))
      PageIconButton({ glyph: $r('app.media.ha_more'),
        label: '管理会话 ' + item.title,
        available: !this.running && !this.busy,
        main: false,
        onActivate: () => this.openTaskActions(item) })
    }.width('100%').backgroundColor(this.activeId === item.id ? $r('app.color.theme_selected') : Color.Transparent).borderRadius(9)
  }

  @Builder
  sidebar() {
    Column({ space: this.mobile ? 8 : 13 }) {
      Row({ space: 10 }) {
        Image($r('app.media.ha_brand')).width(34).height(34).accessibilityLevel('no')
        Text($r('app.string.app_name')).fontSize(19).fontWeight(FontWeight.Bold).fontColor(INK)
        Blank()
        if (this.mobile) {
          PageIconButton({ glyph: $r('app.media.ha_skills'),
            label: '手机工具',
            available: this.ready && !this.running && !this.busy,
            main: false,
            onActivate: () => this.openUtility('quick-tools') })
        }
        if (this.mobile || this.widthVp < 760) {
          PageIconButton({ glyph: $r('app.media.ha_close'),
            label: '收起会话历史',
            available: true,
            main: false,
            onActivate: () => { this.back() } })
        }
      }.width('100%')
      PageMenuButton({ glyph: $r('app.media.ha_new'),
        label: this.mobile ? '新建对话' : '新建任务',
        available: this.ready && !this.running && !this.busy,
        main: true,
        onActivate: () => this.newTask() })
      Row({ space: 4 }) {
        Image($r('app.media.ha_search')).width(19).height(19).fillColor(MUTED)
          .margin({ left: 9 }).accessibilityLevel('no')
        TextInput({ text: this.query, placeholder: '搜索会话或消息' })
          .id('sidebar-search-input')
          .layoutWeight(1).maxLength(120)
          .height(44).borderRadius(9).padding({ left: 4, right: 4 }).placeholderColor(PLACEHOLDER)
          .backgroundColor(Color.Transparent).fontColor(INK).fontSize(14).onChange((s: string) => { this.setQuery(s) })
        if (this.query) {
          PageIconButton({ glyph: $r('app.media.ha_close'),
            label: '清空搜索',
            available: true,
            main: false,
            onActivate: () => this.setQuery('') })
        }
      }.width('100%').borderRadius(11).backgroundColor(CANVAS)
      if (this.query.trim()) {
        Text(this.searchPending ? '正在搜索…' : this.searchFailed ? '搜索失败，请重试' :
          this.searchHits.length ? '搜索结果' : '没有匹配的会话或消息').fontSize(12).fontColor(MUTED).width('100%')
        List({ space: 5 }) {
          ForEach(this.searchHits, (hit: SearchHit) => {
            ListItem() { this.sessionRow(hit, hit.snippet, hit.role, hit.turnIndex) }
          }, (hit: SearchHit) => hit.id.toString() + ':' + hit.turnIndex.toString() + ':' +
            hit.title + ':' + hit.snippet + ':' + (hit.pinned ? '1' : '0'))
        }.layoutWeight(1).width('100%')
      } else {
        Text(this.mobile ? '最近会话' : '最近任务').fontSize(12).fontColor(MUTED).width('100%')
        List({ space: 5 }) {
          ForEach(this.sessions, (item: Summary) => {
            ListItem() { this.sessionRow(item, '', '', -1) }
          }, (item: Summary) => item.id.toString() + ':' + item.title + ':' + (item.pinned ? '1' : '0'))
        }.layoutWeight(1).width('100%')
      }
      Divider().color(LINE)
      if (!this.mobile) {
        PageMenuButton({ glyph: $r('app.media.ha_todo'),
          label: this.todoRemaining > 0 ? '我的待办（' + this.todoRemaining.toString() + '）' : '我的待办',
          available: this.ready && !this.running && !this.busy,
          main: false,
          onActivate: () => this.showTodos() })
        PageMenuButton({ glyph: $r('app.media.ha_skills'),
          label: '技能与模板',
          available: this.ready && !this.running && !this.busy,
          main: false,
          onActivate: () => this.openUtility('skills') })
      }
      if (this.turns.length > 0 && !this.running && !this.busy) {
        PageMenuButton({ glyph: $r('app.media.ha_export'),
          label: '导出会话',
          available: true,
          main: false,
          onActivate: () => { this.panel = ''; this.exportChat() } })
        PageMenuButton({ glyph: $r('app.media.ha_export'),
          label: '导出跨端包',
          available: true,
          main: false,
          onActivate: () => { this.panel = ''; void this.exportCrossDeviceBundle() } })
      }
      if (!this.running && !this.busy) {
        PageMenuButton({ glyph: $r('app.media.ha_file'),
          label: '导入跨端包',
          available: this.ready,
          main: false,
          onActivate: () => { this.panel = ''; void this.importCrossDeviceBundle() } })
      }
      if (this.mobile) {
        PageMenuButton({ glyph: $r('app.media.ha_history'),
          label: '执行记录',
          available: true,
          main: false,
          onActivate: () => this.openMobilePanel('log') })
      }
      if (!this.mobile) {
        Column({ space: 5 }) {
          Row({ space: 6 }) {
            Text('工作区').fontSize(12).fontColor(MUTED).layoutWeight(1)
            if (this.projectGuide) {
              Text('AGENTS.md').fontSize(10).fontColor(ACCENT).fontWeight(FontWeight.Bold)
            }
          }.width('100%')
          Text(this.folder || '选择本地文件夹  ＋').fontSize(14).fontColor(ACCENT).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%').alignItems(HorizontalAlign.Start).onClick(() => this.choose())
        if (this.workspace.uri.startsWith('file://') && !this.running) {
          Text('断开工作区').width('100%').fontSize(12).fontColor(MUTED).onClick(() => this.disconnect())
        }
      }
      PageMenuButton({ glyph: $r('app.media.ha_settings'),
        label: '模型配置与外观',
        available: this.ready && !this.running && !this.busy,
        main: false,
        onActivate: () => this.openProfilePicker() })
    }.width(this.mobile ? Math.min(310, this.widthVp * 0.86) : 236).height('100%')
      .padding(this.mobile ? 12 : 16).backgroundColor($r('app.color.theme_panel'))
      .border({ width: { right: this.mobile ? 0 : 1 }, color: LINE })
  }

  @Builder
  canvasSidebar(closable: boolean) {
    DesktopCanvas({
      activeTab: this.canvasTab,
      closable: closable,
      mobile: this.mobile,
      busy: this.busy,
      running: this.running,
      hasWorkspace: !!this.workspace.uri,
      folderName: this.folder,
      currentDir: this.workspaceDir,
      hasAgentsGuide: !!this.projectGuide,
      entries: this.workspaceEntries,
      artifact: this.artifact,
      artifactText: this.artifactText,
      canExportArtifact: this.workspace.uri.startsWith('mobile:') && !!this.artifact,
      pendingTool: this.pending,
      pendingDiff: this.pendingDiff,
      pendingTable: this.pendingTable,
      steps: this.steps,
      usage: this.taskUsage,
      onSelectTab: (tab: string) => { this.canvasTab = tab },
      onClose: () => { this.back() },
      onChooseWorkspace: () => { this.choose() },
      onRefreshDir: (dir: string) => { void this.refreshWorkspaceInspector(dir) },
      onOpenFile: (path: string) => { void this.openCanvasFile(path) },
      onInsertReference: (path: string) => { this.insertFileReference(path) },
      onPreviewStep: (step: string) => { void this.previewStep(step) },
      onExportArtifact: () => { void this.exportArtifact() },
      onCopyText: (text: string) => { void this.copyText(text) }
    })
  }

  @Builder
  intro() {
    if (this.mobile) {
      AgentHome({ configured: !!this.configured, chatOnly: this.chatOnly,
        hasDraft: !!this.draft.trim() || this.attachments.length > 0, remaining: this.todoRemaining,
        available: this.ready && !this.busy && !this.running,
        onAction: (key: string) => this.homeAction(key),
        onPrompt: (prompt: string) => this.setSuggestedDraft(prompt) })
    } else {
      Column({ space: 16 }) {
        Text(this.formFactor === 'tablet' ? '平板随身与目录双模工作台' : '桌面目录级智能体工作台')
          .fontSize(28).fontWeight(FontWeight.Bold).fontColor(INK).width('100%')
        Text(this.workspace.uri.startsWith('file://')
          ? '已连接本地工作区「' + this.folder + '」' + (this.projectGuide ? '（已自动识别 AGENTS.md 规范）' : '') + '。可在右侧工作台浏览目录、并排审查表格与修改 Diff。'
          : (this.formFactor === 'tablet'
            ? '当前处于会话沙箱模式，可直接添加附件、图片提字或管理待办；也可挂载本地文件夹进入完整目录工作台。'
            : '连接自己的模型并挂载本地项目文件夹后，助手可并行检索多份材料、生成 Word/Excel 交付物并在右侧画布并排预览。'))
          .width('100%').fontColor(MUTED).fontSize(15).lineHeight(23)
        Row({ space: 10 }) {
          PageTextButton({ label: this.configured ? '切换模型' : '配置模型',
            main: true, mobile: this.mobile, onActivate: () => this.openProfilePicker() })
          PageTextButton({ label: this.workspace.uri.startsWith('file://') ? '更换工作区' : '选择工作区',
            main: false, mobile: this.mobile, onActivate: () => this.choose() })
          PageTextButton({ label: '技能与模板',
            main: false, mobile: this.mobile, onActivate: () => this.openUtility('skills') })
          PageTextButton({ label: this.todoRemaining > 0 ? '待办 (' + this.todoRemaining.toString() + ')' : '我的待办',
            main: false, mobile: this.mobile, onActivate: () => this.showTodos() })
        }.width('100%')
        Divider().color(LINE).margin({ top: 6, bottom: 2 })
        Text('推荐桌面任务  ·  快捷键：Ctrl+Enter 发送 · Ctrl+K 搜索会话 · Esc 停止或返回')
          .width('100%').fontColor(MUTED).fontSize(12)
        ForEach([
          '盘点当前工作区目录，梳理主要文件内容、待决问题与行动建议',
          '整理工作区中的会议纪要，列出负责人和截止日期并同步加入本机待办',
          '根据工作区资料生成一份结构清晰的「项目周报.docx」，先让我核对再写入'
        ], (suggestion: string) => {
          Row({ space: 12 }) {
            Text(suggestion).fontSize(14).lineHeight(22).fontColor(INK).layoutWeight(1)
            Text('↗').fontSize(17).fontColor(ACCENT)
          }.width('100%').padding(13).backgroundColor(SURFACE).borderRadius(12)
            .onClick(() => { this.draft = suggestion })
        })
        Text(this.usesSandbox() ? '离线示例  ·  无需配置模型，体验创建并预览周计划表格  →' :
          '离线示例  ·  在所选工作区目录中创建周计划表格并在画布预览  →')
          .fontColor(ACCENT).fontSize(14).width('100%').padding({ top: 4, bottom: 8 }).onClick(() => this.send(true))
      }.width('100%').constraintSize({ maxWidth: 680 }).alignItems(HorizontalAlign.Start)
        .padding({ top: 24, bottom: 20 })
    }
  }
  private approvalArguments(name: string, args: string): string {
    try {
      const data = JSON.parse(args) as ApprovalArguments
      switch (name) {
        case 'web_search': return '搜索词\n' + (data.query ?? '') + '\n\n搜索服务\n' + this.template
        case 'fetch_url': return '网址\n' + (data.url ?? '')
        case 'make_dir': return '目录位置\n' + (data.path ?? '')
        case 'write_file': return '文件位置\n' + (data.path ?? '') + '\n\n写入内容\n' + (data.content ?? '')
        case 'edit_file': return '文件位置\n' + (data.path ?? '') + '\n\n查找原文\n' + (data.oldText ?? '') +
          '\n\n替换为\n' + (data.newText ?? '')
        case 'create_docx': return '文件位置\n' + (data.path ?? '') + '\n\n标题\n' + (data.title ?? '') +
          '\n\n文档正文\n' + (data.paragraphs ?? []).join('\n\n')
        case 'create_xlsx': return '文件位置\n' + (data.path ?? '') + '\n\n工作表\n' + (data.sheetName ?? '') +
          '\n\n表格内容\n' + JSON.stringify(data.rows ?? [], null, 2)
        default: return JSON.stringify(data, null, 2)
      }
    } catch (_) { return args }
  }

  private approvalDetail(name: string): string {
    switch (name) {
      case 'web_search': return '搜索词将发给所选搜索服务。请核对搜索词和地址。'
      case 'fetch_url': return '即将访问外部网站。请核对网址。'
      case 'add_todos': return '确认后将以下事项加入本机待办。'
      case 'complete_todos': return '确认后将按编号更新本机待办完成状态。'
      case 'create_calendar_event': return '确认后打开系统日历编辑页，由你决定是否保存。'
      default: return '此操作会修改「' + (this.folder || '当前任务') + '」中的文件。可核对下方变更或补充修改意见。'
    }
  }


  @Builder
  approval() {
    ApprovalCard({
      pending: this.pending,
      detail: this.approvalDetail(this.pending),
      preview: this.preview,
      diff: this.pendingDiff,
      tableRows: this.pendingTable,
      mobile: this.mobile,
      compactHeight: this.heightVp < 480,
      onDecide: (decision: ApprovalDecision) => this.decide(decision),
      onStop: () => this.stop()
    })
  }

  @Builder
  header() {
    if (this.mobile) {
      Row({ space: 4 }) {
        PageIconButton({ glyph: $r('app.media.ha_menu'),
          label: '会话历史',
          available: this.editIndex < 0,
          main: false,
          onActivate: () => this.openMobilePanel('menu') })
        Button({ type: ButtonType.Normal }) {
          Row({ space: 7 }) {
            Image($r('app.media.ha_brand')).width(26).height(26).accessibilityLevel('no')
            Text(this.offline ? '离线示例' : this.profileName || this.configured || 'Hagent')
              .fontSize(16).fontWeight(FontWeight.Medium).fontColor(INK).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: this.widthVp - 180 })
            Image($r('app.media.ha_down')).width(15).height(15).fillColor(MUTED).accessibilityLevel('no')
          }.justifyContent(FlexAlign.Center)
        }.backgroundColor(Color.Transparent).layoutWeight(1).height(44).padding({ left: 4, right: 4 })
          .enabled(!this.running && !this.busy && this.editIndex < 0)
          .accessibilityDescription('切换模型配置').onClick(() => this.openProfilePicker())
        PageIconButton({ glyph: $r('app.media.ha_new'),
          label: '新建对话',
          available: !this.running && !this.busy && this.ready && this.editIndex < 0,
          main: false,
          onActivate: () => this.newTask() })
      }.width('100%').height(48)
    } else {
      Row({ space: 8 }) {
        if (!this.capabilities().supportsSplitSidebar) {
          PageTextButton({ label: '会话', main: false, mobile: this.mobile, onActivate: () => { this.panel = 'menu' } })
        }
        Text(this.title).fontSize(17).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if ((this.taskUsage.promptTokens + this.taskUsage.completionTokens) > 0 && this.widthVp >= 760) {
          Text((this.taskUsage.promptTokens + this.taskUsage.completionTokens).toString() + ' tokens')
            .fontSize(12).fontColor(MUTED)
        }
        if (this.widthVp >= 560) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 5 }) {
              Text(this.offline ? '离线示例' : this.profileName || this.configured || '尚未配置模型')
                .fontColor(ACCENT).fontSize(13).fontWeight(FontWeight.Medium)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: 180 })
              Image($r('app.media.ha_down')).width(13).height(13).fillColor(ACCENT).accessibilityLevel('no')
            }
          }.height(34).padding({ left: 10, right: 8 }).backgroundColor(SURFACE).borderRadius(9)
            .enabled(!this.running && !this.busy && this.editIndex < 0)
            .onClick(() => this.openProfilePicker())
        }
        if (!this.capabilities().supportsSplitCanvas) {
          PageTextButton({ label: '画布', main: false, mobile: this.mobile, onActivate: () => { this.panel = 'log' } })
        }
      }.width('100%').height(44)
    }
  }
  private dismissKeyboard(): void {
    if (this.mobile) {
      try { this.getUIContext().getFocusController().clearFocus() } catch (_) {}
    }
  }

  private openMobilePanel(panel: string): void {
    this.dismissKeyboard()
    this.panel = panel
  }

  private setSuggestedDraft(prompt: string): void {
    if (!this.draft.trim() && !this.attachments.length && !this.running && !this.busy &&
        this.editIndex < 0 && (!this.scope || this.scope === this.currentScope())) {
      this.draft = prompt
      this.panel = ''
    } else if (this.draft.trim() || this.attachments.length) {
      this.showPhoneFeedback('请先发送或清空已有草稿，再使用模板。')
    } else {
      this.showPhoneFeedback('请切回会话原配置或另开对话，再使用模板。')
    }
  }

  private homeAction(action: string): void {
    if (!this.ready || this.busy || this.running || this.editIndex >= 0) return
    switch (action) {
      case 'models': this.openProfilePicker(); break
      case 'demo': this.send(true); break
      case 'files':
        if (!this.configured || this.chatOnly) return
        if (this.scope && this.scope !== this.currentScope()) {
          this.showPhoneFeedback('请切回会话原配置或另开对话，再添加附件。')
        } else {
          this.dismissKeyboard()
          this.panel = ''
          this.addAttachments()
        }
        break
      case 'ocr': this.recognizePhoneImage(); break
      case 'vision': this.panel = ''; void this.addVisionImage(); break
      case 'voice': this.panel = ''; void this.toggleVoiceInput(); break
      case 'export-bundle': this.panel = ''; void this.exportCrossDeviceBundle(); break
      case 'import-bundle': this.panel = ''; void this.importCrossDeviceBundle(); break
      case 'todos': this.showTodos(); break
      case 'calendar': this.openSystemCalendar(); break
      case 'skills': this.openUtility('skills'); break
      case 'workspace':
        this.panel = ''
        void this.choose()
        break
    }
  }

  private enqueuePhoneInput(input: PhoneInput): void {
    if (this.phoneInputs.length >= 6) {
      this.phoneInboxFull = true
      return
    }
    this.phoneInputs = this.phoneInputs.concat([input])
    this.offerIdlePhoneInput()
  }

  private canOpenPhoneInput(): boolean {
    return (this.mobile || this.formFactor === 'tablet') && this.ready && !this.running && !this.busy && !this.pending &&
      this.editIndex < 0 && !this.discardDraft && !this.taskAction && !this.panel && !this.shareRecoveryText
  }

  private offerIdlePhoneInput(): void {
    if (!this.canOpenPhoneInput() || this.activeId || this.draft || this.attachments.length) return
    const kind = this.phoneInputs[0]?.kind
    if (kind === 'share' || kind === 'share-image' || kind === 'share-file' ||
        kind === 'share-bundle' || kind === 'todos' || kind === 'new' || kind === 'voice') {
      this.openQueuedPhoneInput()
    }
  }

  private skipQueuedPhoneInput(): void {
    if (!this.canOpenPhoneInput()) return
    this.phoneInputs = this.phoneInputs.slice(1)
    this.phoneInboxFull = false
  }

  private openQueuedPhoneInput(): void {
    const input = this.phoneInputs[0]
    if (!input || !this.canOpenPhoneInput()) return
    this.skipQueuedPhoneInput()
    switch (input.kind) {
      case 'share': this.openIntake(input); break
      case 'share-image': this.openSharedImage?.(input); break
      case 'share-file': this.openSharedFile?.(input); break
      case 'share-bundle': this.openSharedBundle?.(input); break
      case 'voice': this.openVoiceShortcut?.(); break
      case 'ocr':
        if (input.text) this.openIntake(input)
        else this.openUtility('ocr-confirm')
        break
      case 'todos': this.showTodos(); break
      case 'new': this.newTask(); break
    }
  }

  private queuedPhoneHint(): string {
    switch (this.phoneInputs[0]?.kind) {
      case 'share': return '审阅分享内容'
      case 'share-image': return '审阅分享的图片'
      case 'share-file': return '接收分享的文档'
      case 'share-bundle': return '导入跨端任务包'
      case 'voice': return '开始语音输入'
      case 'ocr': return '图片提字快捷方式'
      case 'todos': return '打开我的待办'
      default: return '新建对话快捷方式'
    }
  }

  private openUtility(panel: string): void {
    if (panel === this.panel) return
    this.utilitySources.set(panel, this.panel)
    this.openMobilePanel(panel)
  }

  private closeUtility(): void {
    if (this.busy) return
    this.dismissKeyboard()
    const panel = this.panel
    this.panel = this.utilitySources.get(panel) ?? ''
    this.utilitySources.delete(panel)
    if (panel === 'intake') {
      this.intakeInput = undefined
      this.intakeError = ''
    } else if (panel === 'todos') {
      this.todoInitialText = ''
    }
  }

  private openIntake(input: PhoneInput): void {
    this.intakeInput = input
    this.intakeError = ''
    this.intakeRetryText = ''
    this.openUtility('intake')
  }

  private insertPhoneText(text: string): void {
    if (this.panel !== 'intake' || this.busy || this.running || this.editIndex >= 0 || !text.trim()) return
    this.intakeRetryText = text
    if (this.scope && this.scope !== this.currentScope()) {
      this.intakeError = '请切回会话原配置或另开对话。可以先把这段文字放回待审阅列表。'
      return
    }
    const next = appendPhoneText(this.draft, text, PHONE_TEXT_LIMIT)
    if (next === undefined) {
      this.intakeError = '合并后会超过 12000 字。请缩短上面的文字，或放回待审阅列表后调整原草稿。'
      return
    }
    this.draft = next
    this.tip = '已放入草稿'
    this.closeUtility()
    this.panel = ''
  }

  private deferIntake(): void {
    const input = this.intakeInput
    if (!input || this.busy) return
    const deferred: PhoneInput = { kind: input.kind, text: this.intakeRetryText || input.text }
    this.phoneInputs = [deferred].concat(this.phoneInputs)
    this.closeUtility()
  }

  private async recognizePhoneImage(): Promise<void> {
    if (!this.ready || this.busy || this.running || this.editIndex >= 0) return
    const uri = this.sharedImageUri
    this.sharedImageUri = ''
    if (this.panel === 'ocr-confirm') this.closeUtility()
    this.dismissKeyboard()
    this.busy = true
    this.phoneStatus = '正在提取图片文字…'
    try {
      const text = uri ? await recognizeImageUri(uri) : await pickText(this.context())
      if (text) this.openIntake({ kind: 'ocr', text: text })
    } catch (error) {
      this.showPhoneFeedback((error as Error).message)
    } finally {
      this.phoneStatus = ''
      this.busy = false
    }
  }

  private setKeepalive(active: boolean): void {
    if (active) beginBackgroundKeepalive()
    else endBackgroundKeepalive()
  }

  private openSharedImage(input: PhoneInput): void {
    this.sharedImageUri = input.uri ?? ''
    this.openUtility('ocr-confirm')
  }

  private async openSharedFile(input: PhoneInput): Promise<void> {
    const uri = input.uri ?? ''
    if (!uri || this.busy || this.running) return
    if (!this.usesSandbox()) {
      this.showPhoneFeedback('当前处于工作区目录模式，请直接在右侧浏览或添加文件。')
      return
    }
    this.busy = true
    try {
      await this.ensureMobile()
      const staged = await this.workspace.stageExternalFileUri(uri, input.text || 'shared-file')
      this.attachments = this.attachments.concat([staged])
      this.tip = '已接收分享文档，发送后模型可读取。'
    } catch (error) {
      this.showPhoneFeedback((error as Error).message || '未能接收分享文档。')
    } finally {
      this.busy = false
    }
  }

  private async openSharedBundle(input: PhoneInput): Promise<void> {
    const uri = input.uri ?? ''
    if (!uri || this.busy || this.running || !this.history) {
      await this.importCrossDeviceBundle()
      return
    }
    this.busy = true
    try {
      const f = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY)
      try {
        const stat = await fileIo.stat(f.fd)
        const buf = new ArrayBuffer(stat.size)
        await fileIo.read(f.fd, buf)
        await this.restoreFromBundleBytes(new Uint8Array(buf))
      } finally {
        await fileIo.close(f)
      }
    } catch (error) {
      this.showPhoneFeedback((error as Error).message || '未能导入跨端任务包。')
    } finally {
      this.busy = false
    }
  }

  private openVoiceShortcut(): void {
    void this.toggleVoiceInput()
  }

  private async addVisionImage(): Promise<void> {
    if (!this.ready || this.busy || this.running || !this.configured) return
    const uri = this.sharedImageUri
    this.sharedImageUri = ''
    if (this.panel === 'ocr-confirm') this.closeUtility()
    this.busy = true
    this.phoneStatus = '正在处理图片（去 EXIF 与缩放）…'
    try {
      const encoded = uri
        ? await encodeImageUriForVision(uri, '分享图片')
        : await pickVisionImage(this.context())
      if (encoded) {
        this.visionImages = this.visionImages.concat([encoded])
        this.tip = '已附加视觉图片（自动去除 EXIF）。'
      }
    } catch (error) {
      this.showPhoneFeedback((error as Error).message || '图片处理失败。')
    } finally {
      this.phoneStatus = ''
      this.busy = false
    }
  }

  private removeVisionImage(index: number): void {
    this.visionImages = this.visionImages.filter((_: VisionImageData, i: number) => i !== index)
  }

  private async toggleVoiceInput(): Promise<void> {
    if (this.running || this.busy || !this.ready) return
    if (this.voiceListening) {
      this.voiceListening = false
      await stopVoiceInput(false)
      return
    }
    this.voiceBaseDraft = this.draft
    this.voiceListening = true
    await startVoiceInput(
      this.context(),
      (partial: string, isFinal: boolean) => {
        const prefix = this.voiceBaseDraft ? this.voiceBaseDraft + ' ' : ''
        const combined = (prefix + partial).slice(0, PHONE_TEXT_LIMIT)
        this.draft = combined
        if (isFinal) this.voiceBaseDraft = combined
      },
      (errorMessage: string) => {
        this.voiceListening = false
        if (errorMessage) this.showPhoneFeedback(errorMessage)
      }
    )
  }

  private captureContinuation(): string {
    if (!this.activeId && !this.turns.length && !this.draft.trim()) return ''
    return encodeContinuationPayload({
      title: this.title,
      draft: this.draft,
      turns: this.turns.map((t: Turn): ContinuationTurn => ({ role: t.role, content: t.content })),
      steps: this.steps,
      modelHint: {
        address: this.endpoint,
        model: this.configured,
        chatOnly: this.chatOnly
      }
    })
  }

  private async applyContinuation(payload: ContinuationPayload): Promise<void> {
    if (!this.ready || this.running || this.busy) return
    const matched = matchContinuationProfile(this.profiles, payload.modelHint)
    if (matched && matched.id !== this.profileId && this.profilesStore) {
      try {
        this.profilesStore.select(matched.id)
        this.readProfiles()
      } catch (_) {}
    }
    this.fresh(false)
    this.title = payload.title || '跨端接续对话'
    this.draft = payload.draft
    this.turns = payload.turns.map((t: ContinuationTurn): Turn => ({ role: t.role, content: t.content }))
    this.steps = payload.steps.slice()
    const db = this.history
    if (db && this.turns.length > 0) {
      try {
        const newId = this.nextTaskId()
        this.activeId = newId
        const scope = this.currentScope()
        this.scope = scope
        await db.begin(newId, this.turns[0].content, scope, false)
        for (let i = 1; i < this.turns.length; i++) {
          await db.add(newId, this.turns[i].role, this.turns[i].content)
        }
        this.sessions = await db.list()
        this.refreshSearch()
      } catch (_) {}
    }
    this.tip = '已接续跨端会话' + (payload.truncated ? '（较早消息已裁剪）' : '')
  }

  private async exportCrossDeviceBundle(): Promise<void> {
    if (this.busy || this.running || !this.turns.length) return
    this.busy = true
    try {
      const files: BundleFile[] = this.usesSandbox() ? await this.workspace.collectTaskFiles() : []
      const bytes = packHagentBundle({
        version: 1,
        title: this.title,
        draft: this.draft,
        turnsJson: JSON.stringify(this.turns.map((t: Turn): ContinuationTurn => ({ role: t.role, content: t.content }))),
        steps: this.steps,
        modelAddress: this.endpoint,
        modelId: this.configured,
        chatOnly: this.chatOnly,
        files: files.map((f: BundleFile) => f.path)
      }, files)
      const safeName = (this.title || 'hagent-session').replace(/[\\/:*?"<>|\s]+/g, '_').slice(0, 40) + '.hagent.zip'
      if (await this.workspace.exportSessionBundle(this.context(), safeName, bytes)) {
        this.tip = '已导出跨端任务包'
      }
    } catch (error) {
      this.showPhoneFeedback((error as Error).message || '导出跨端任务包失败。')
    } finally {
      this.busy = false
    }
  }

  private async importCrossDeviceBundle(): Promise<void> {
    if (this.busy || this.running || !this.ready) return
    this.busy = true
    try {
      const bytes = await this.workspace.importSessionBundle(this.context())
      if (bytes) {
        await this.restoreFromBundleBytes(bytes)
      }
    } catch (error) {
      this.showPhoneFeedback((error as Error).message || '导入跨端任务包失败。')
    } finally {
      this.busy = false
    }
  }

  private async restoreFromBundleBytes(bytes: Uint8Array): Promise<void> {
    const unpacked = unpackHagentBundle(bytes)
    const matched = matchContinuationProfile(this.profiles, {
      address: unpacked.manifest.modelAddress,
      model: unpacked.manifest.modelId,
      chatOnly: unpacked.manifest.chatOnly
    })
    if (matched && matched.id !== this.profileId && this.profilesStore) {
      try {
        this.profilesStore.select(matched.id)
        this.readProfiles()
      } catch (_) {}
    }
    let parsedTurns: Turn[] = []
    try {
      const raw = JSON.parse(unpacked.manifest.turnsJson) as Turn[]
      if (Array.isArray(raw)) {
        parsedTurns = raw.map((t: Turn): Turn => ({ role: t.role, content: t.content }))
      }
    } catch (_) {}
    this.fresh(false)
    this.activeId = this.nextTaskId()
    this.title = unpacked.manifest.title || '导入的跨端任务'
    this.draft = unpacked.manifest.draft
    this.turns = parsedTurns
    this.steps = unpacked.manifest.steps.slice()
    if (unpacked.files.length > 0 && this.usesSandbox()) {
      await this.ensureMobile()
      await this.workspace.restoreTaskFiles(unpacked.files)
    }
    const db = this.history
    if (db && this.turns.length > 0) {
      const scope = this.currentScope()
      this.scope = scope
      await db.begin(this.activeId, this.turns[0].content, scope, false)
      for (let i = 1; i < this.turns.length; i++) {
        await db.add(this.activeId, this.turns[i].role, this.turns[i].content)
      }
      this.sessions = await db.list()
      this.refreshSearch()
    }
    this.tip = '已导入跨端任务包' + (unpacked.files.length > 0 ? '（含 ' + unpacked.files.length.toString() + ' 个附件）' : '')
  }

  private showPhoneFeedback(message: string): void {
    try { this.getUIContext().getPromptAction().showToast({ message: message, duration: 2000 }) }
    catch (_) { this.tip = message }
  }

  private async refreshTodos(): Promise<void> {
    const revision = ++this.todoRevision
    try {
      const items = await this.history?.listTodos()
      if (items && revision === this.todoRevision) {
        this.todoItems = items
        this.todoRemaining = items.filter((item: TodoItem) => !item.done).length
        this.todoLoadError = ''
        void syncTodoWidgets(
          this.context(),
          this.todoRemaining,
          items.filter((item: TodoItem) => !item.done).map((item: TodoItem) => item.text)
        )
      }
    } catch (_) {
      if (revision === this.todoRevision) this.todoLoadError = '暂时无法读取本机待办。'
    }
  }

  private showTodos(text: string = ''): void {
    if (!this.ready || this.busy || this.running) return
    this.todoInitialText = text
    this.openUtility('todos')
    this.refreshTodos()
  }

  private async saveTodos(items: string[]): Promise<number> {
    const db = this.history
    if (!db) throw new Error('本机待办暂不可用。')
    const count = await db.addTodos(items)
    await this.refreshTodos()
    return count
  }

  private async addTodoItems(items: string[]): Promise<string> {
    if (!this.ready || this.busy || this.running) return '还有其他操作正在处理，请稍后重试。'
    this.busy = true
    try {
      const count = await this.saveTodos(items)
      if (count === 0) this.showPhoneFeedback('这些事项已在待办中。')
      return ''
    } catch (error) {
      return (error as Error).message || '未能保存待办，请重试。'
    } finally { this.busy = false }
  }

  private async updateTodos(operation: string, id: number = 0, done: boolean = false): Promise<void> {
    const db = this.history
    if (!db || this.busy || this.running) return
    this.busy = true
    try {
      switch (operation) {
        case 'toggle': await db.setTodoDone(id, done); break
        case 'delete': await db.deleteTodo(id); break
        case 'clear': await db.clearDoneTodos(); break
      }
      await this.refreshTodos()
    } catch (_) { this.showPhoneFeedback('未能更新待办，请重试。') }
    finally { this.busy = false }
  }

  private async openSystemCalendar(title: string = '新日程', due?: number): Promise<void> {
    if (!this.ready || this.busy || this.running) return
    this.dismissKeyboard()
    this.busy = true
    try {
      if (due !== undefined && due > 0) {
        const ok = await openTodoReminderInCalendar(this.context(), title, due)
        this.showPhoneFeedback(ok ? '已打开系统日历提醒' : '未保存日程提醒')
        return
      }
      const halfHour = 30 * 60 * 1000
      const start = Math.ceil(Date.now() / halfHour) * halfHour
      const saved = await editCalendar(this.context(), title, start, start + 2 * halfHour, '')
      this.showPhoneFeedback(saved ? '已保存到系统日历' : '未保存日程')
    } catch (error) { this.showPhoneFeedback((error as Error).message) }
    finally { this.busy = false }
  }

  private availableTools(): Tool[] {
    if (this.chatOnly) return []
    const tools = webTools(this.template)
    for (const tool of mobileTools(
      (items: string[]) => this.saveTodos(items),
      (title: string, start: number, end: number, notes: string) => editCalendar(this.context(), title, start, end, notes),
      async (): Promise<TodoSnapshot[]> => {
        const list = await this.history?.listTodos() ?? []
        return list.map((item: TodoItem): TodoSnapshot => ({ id: item.id, text: item.text, done: item.done, due: item.due }))
      },
      async (ids: number[], done: boolean): Promise<number> => {
        const db = this.history
        if (!db) throw new Error('本机待办暂不可用。')
        const updated = await db.setTodosDoneBatch(ids, done)
        await this.refreshTodos()
        return updated
      },
      async (id: number, due: number): Promise<boolean> => {
        const db = this.history
        if (!db) throw new Error('本机待办暂不可用。')
        await db.setTodoDue(id, due)
        await this.refreshTodos()
        return true
      }
    )) {
      tools.push(tool)
    }
    return tools
  }


  private showMessageActions(index: number): void {
    if (this.running || this.busy || this.editIndex >= 0 || !this.turns[index]) return
    this.messageActionIndex = index
    this.openMobilePanel('message-actions')
  }

  private messageText(index: number): string {
    const turn = this.turns[index]
    return turn ? (turn.role === 'assistant' ? this.visibleReply(turn, index) : copyMessage(turn)) : ''
  }

  private messageCommand(action: string): void {
    const index = this.messageActionIndex
    if (index < 0 || this.panel !== 'message-actions' || this.busy || this.running) return
    this.panel = ''
    this.messageActionIndex = -1
    const text = this.messageText(index)
    switch (action) {
      case 'copy': this.copyText(text); break
      case 'share': this.sharePhoneText(text); break
      case 'edit': this.startEdit(index); break
      case 'retry': this.regenerate(index); break
      case 'speak': this.readAloud(index); break
      case 'todo': this.openMessageTodo(text); break
    }
  }

  private async sharePhoneText(text: string): Promise<void> {
    if (this.busy || this.shareRecoveryText || !text.trim()) return
    this.busy = true
    try { await shareText(this.context(), text) }
    catch (error) {
      this.shareRecoveryMessage = (error as Error).message || '无法打开系统分享面板。'
      this.shareRecoveryText = text
    } finally { this.busy = false }
  }

  private closeShareRecovery(copy: boolean): void {
    const text = this.shareRecoveryText
    this.shareRecoveryText = ''
    this.shareRecoveryMessage = ''
    if (copy && text) this.copyText(text)
  }


  private stopReading(): void {
    this.speechRevision++
    this.speakingIndex = -1
    stopSpeaking()
  }

  private async readAloud(index: number): Promise<void> {
    if (this.speakingIndex === index) { this.stopReading(); return }
    const revision = ++this.speechRevision
    this.speakingIndex = index
    try {
      await speakText(this.messageText(index), () => {
        if (this.speechRevision === revision) this.speakingIndex = -1
      })
    } catch (error) {
      if (this.speechRevision === revision) this.tip = (error as Error).message
    }
  }

  private openMessageTodo(text: string): void {
    if (text.trim()) this.showTodos(text)
  }


  @Builder
  userBubble(m: Turn, index: number) {
    Column({ space: 7 }) {
      Column({ space: 8 }) {
        Text(presentMessage(m.content).text).fontSize(16).lineHeight(25).fontColor(INK)
          .copyOption(CopyOptions.LocalDevice)
        if ((m.images?.length ?? 0) > 0) {
          Text('[视觉图片 ' + (m.images?.length ?? 0).toString() + ' 张]')
            .fontSize(12).fontColor(ACCENT)
        }
        ForEach(presentMessage(m.content).files, (path: string) => {
          Row({ space: 7 }) {
            Image($r('app.media.ha_file')).width(19).height(19).fillColor(ACCENT).accessibilityLevel('no')
            Text(displayFileName(path)).fontSize(13).fontColor(INK).layoutWeight(1)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.width('100%').padding(8).backgroundColor($r('app.color.theme_attachment')).borderRadius(10)
        }, (path: string) => path)
      }.padding({ left: 14, right: 14, top: 11, bottom: 11 })
        .backgroundColor($r('app.color.theme_user_bubble')).borderRadius(19).constraintSize({ maxWidth: this.mobile ? '88%' : '85%' })
        .alignItems(HorizontalAlign.Start).priorityGesture(LongPressGesture({ duration: 500 }).onAction(() => this.showMessageActions(index)))
      
      Row({ space: 4 }) {
        if (this.mobile) {
          PageIconButton({ glyph: $r('app.media.ha_more'),
            label: '更多消息操作',
            available: !this.running && !this.busy && this.editIndex < 0,
            main: false,
            onActivate: () => this.showMessageActions(index) })
        } else {
          PageTextButton({ label: '复制',
            available: true,
            mobile: this.mobile,
            subtle: true,
            onActivate: () => this.copyText(copyMessage(m)) })
          if (this.mayEdit(index)) {
            PageTextButton({ label: '编辑重发',
              available: true,
              mobile: this.mobile,
              subtle: true,
              onActivate: () => this.startEdit(index) })
          }
          PageTextButton({ label: '更多',
            available: !this.running && !this.busy && this.editIndex < 0,
            mobile: this.mobile,
            subtle: true,
            onActivate: () => this.showMessageActions(index) })
        }
      }
    }.width('100%').alignItems(HorizontalAlign.End)
  }

  @Builder
  assistantBubble(m: Turn, index: number) {
    Column({ space: 8 }) {
      Row({ space: 7 }) {
        Image($r('app.media.ha_brand')).width(26).height(26).accessibilityLevel('no')
        Text(this.offline ? 'Hagent  ·  离线示例' : 'Hagent  ·  AI 生成').fontSize(12).fontColor(MUTED)
        Blank()
      }.width('100%')
      if (index === this.turns.length - 1 && this.lastReasoning) {
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            Text(this.showReasoning ? '▾ 思考过程' : '▸ 查看模型思考过程')
              .fontSize(12).fontWeight(FontWeight.Medium).fontColor(ACCENT).layoutWeight(1)
          }.width('100%').onClick(() => { this.showReasoning = !this.showReasoning })
          if (this.showReasoning) {
            Text(this.lastReasoning).fontSize(13).lineHeight(20).fontColor(MUTED).width('100%')
              .copyOption(CopyOptions.LocalDevice)
          }
        }.width('100%').padding(10).backgroundColor(SURFACE).borderRadius(10)
      }
      MarkdownMessage({ content: this.visibleReply(m, index), streaming: false, onCopy: (value: string) => this.copyText(value) })
      Row({ space: 2 }) {
        if (this.mobile) {
          PageIconButton({ glyph: $r('app.media.ha_copy'),
            label: '复制回答',
            available: true,
            main: false,
            onActivate: () => this.copyText(this.visibleReply(this.turns[index], index)) })
          PageIconButton({ glyph: $r('app.media.ha_more'),
            label: '更多回答操作',
            available: !this.running && !this.busy && this.editIndex < 0,
            main: false,
            onActivate: () => this.showMessageActions(index) })
          if (this.speakingIndex === index) {
            PageIconButton({ glyph: $r('app.media.ha_stop'),
              label: '停止朗读',
              available: true,
              main: false,
              onActivate: () => this.stopReading() })
          }
        } else {
          PageTextButton({ label: '复制',
            available: true,
            mobile: this.mobile,
            subtle: true,
            onActivate: () => this.copyText(this.visibleReply(this.turns[index], index)) })
          if (canRegenerate(this.turns, index) && !this.offline) {
            PageTextButton({ label: '重新生成',
              available: this.mayRegenerate(index),
              mobile: this.mobile,
              subtle: true,
              onActivate: () => this.regenerate(index) })
          }
          PageTextButton({ label: this.speakingIndex === index ? '停止朗读' : '朗读',
            available: true,
            mobile: this.mobile,
            subtle: true,
            onActivate: () => this.readAloud(index) })
          PageTextButton({ label: '更多',
            available: !this.running && !this.busy && this.editIndex < 0,
            mobile: this.mobile,
            subtle: true,
            onActivate: () => this.showMessageActions(index) })
        }
        Blank()
        if (m.versions && m.versions.length > 1) {
          PageIconButton({ glyph: $r('app.media.ha_back'),
            label: '上一回答版本',
            available: this.editIndex < 0 && !this.running && !this.busy && this.selectedVersion(m, index) > 0,
            main: false,
            onActivate: () => this.switchVersion(index, -1) })
          Text((this.selectedVersion(m, index) + 1).toString() + '/' + m.versions.length.toString())
            .fontSize(12).fontColor(MUTED)
          PageIconButton({ glyph: $r('app.media.ha_chevron'),
            label: '下一回答版本',
            available: this.editIndex < 0 && !this.running && !this.busy && this.selectedVersion(m, index) + 1 < m.versions.length,
            main: false,
            onActivate: () => this.switchVersion(index, 1) })
        }
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 4 }).priorityGesture(LongPressGesture({ duration: 500 }).onAction(() => this.showMessageActions(index)))
  }

  @Builder
  transcript() {
    Stack({ alignContent: Alignment.Bottom }) {
      Scroll(this.scroll) {
        Column({ space: 21 }) {
          if (!this.turns.length && !this.running) { this.intro() }
          ForEach(this.turns, (m: Turn, index: number) => {
            Column({ space: 6 }) {
              if (this.matchingIndex === index) {
                Text('搜索命中').fontSize(12).fontWeight(FontWeight.Medium).fontColor(ACCENT).width('100%')
              }
              if (m.role === 'user') {
                this.userBubble(m, index)
              } else if (m.role === 'assistant') {
                this.assistantBubble(m, index)
              } else {
                Text(m.content).fontColor($r('app.color.theme_warning')).fontSize(14).lineHeight(21).padding(10).width('100%')
                  .backgroundColor($r('app.color.theme_warning_note')).borderRadius(11).copyOption(CopyOptions.LocalDevice)
              }
            }.id('transcript-message-' + index.toString()).width('100%').borderRadius(12)
              .padding(this.matchingIndex === index ? 8 : 0)
              .backgroundColor(this.matchingIndex === index ? $r('app.color.theme_selected') : Color.Transparent)
          }, (m: Turn, index: number) => index.toString() + ':' + m.role + ':' + m.content + ':' + (m.selected ?? 0).toString())
          if (!this.capabilities().supportsSplitCanvas) {
            ForEach(this.steps.filter((step: string) => step.indexOf('   已写入  ') === 8), (step: string, index: number) => {
              Row({ space: 9 }) {
                Image($r('app.media.ha_file')).width(23).height(23).fillColor(ACCENT).accessibilityLevel('no')
                Column({ space: 3 }) {
                  Text(displayFileName(step.slice(8 + '   已写入  '.length))).fontSize(14).fontColor(INK)
                    .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text('生成的文件').fontSize(11).fontColor(MUTED)
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                PageTextButton({ label: '预览', main: false, mobile: this.mobile, onActivate: () => this.previewStep(step) })
              }.width('100%').padding(12).backgroundColor(SURFACE).borderRadius(14)
                .border({ width: 1, color: LINE })
            }, (step: string, index: number) => index.toString() + step)
          }
          if (this.running) {
            Column({ space: 10 }) {
              Row({ space: 8 }) {
                LoadingProgress().width(18).height(18).color(ACCENT)
                Text(this.regenerating >= 0 ? '正在重新生成' : this.pending ? '等待你确认操作' : '正在处理')
                  .fontSize(13).fontColor(MUTED).layoutWeight(1)
                if (this.steps.length && !this.capabilities().supportsSplitCanvas) {
                  PageTextButton({ label: '执行记录',
                    available: true,
                    mobile: this.mobile,
                    subtle: true,
                    onActivate: () => { this.panel = 'log' } })
                }
              }.width('100%')
              if (this.reasoningStream) {
                Column({ space: 4 }) {
                  Text('正在思考…').fontSize(12).fontWeight(FontWeight.Medium).fontColor(ACCENT)
                  Text(this.reasoningStream).fontSize(13).lineHeight(19).fontColor(MUTED).width('100%')
                }.width('100%').padding(10).backgroundColor(SURFACE).borderRadius(10)
              }
              if (this.stream) {
                MarkdownMessage({ content: this.stream, streaming: true, onCopy: (value: string) => this.copyText(value) })
              }
            }.width('100%').alignItems(HorizontalAlign.Start)
          }
        }.width('100%').constraintSize({ maxWidth: 820 }).padding({ top: 4, bottom: this.turns.length ? 24 : 8 })
      }.id('transcript-viewport').width('100%').height('100%').align(Alignment.Top)
        .scrollBar(this.mobile ? BarState.Off : BarState.Auto)
        .onWillScroll((x: number, y: number, state: ScrollState, source: ScrollSource) => {
          if (this.mobile && source !== ScrollSource.SCROLLER && source !== ScrollSource.SCROLLER_ANIMATION) {
            this.following = false
          }
        })
        .onDidScroll(() => {
          if (this.mobile && this.scroll.isAtEnd()) this.following = true
        })
      if (this.mobile && !this.following) {
        Row() {
          PageIconButton({ glyph: $r('app.media.ha_arrow_down'),
            label: '回到底部',
            available: true,
            main: false,
            onActivate: () => this.toBottom(true) })
        }.borderRadius(24).backgroundColor($r('app.color.theme_panel'))
          .border({ width: 1, color: LINE }).margin({ bottom: 10 })
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  editComposer() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text('编辑消息').fontSize(15).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
        Button('取消', { type: ButtonType.Normal }).height(36).fontSize(13)
          .fontColor(ACCENT).backgroundColor(Color.Transparent).enabled(!this.busy)
          .onClick(() => this.cancelEdit())
      }.width('100%')
      Text('重发将从此处创建新会话，原会话及草稿会保留。')
        .fontSize(13).lineHeight(18).fontColor(MUTED).width('100%')
      if (this.editAttachments.length) {
        Text('保留原附件  ·  ' + this.editAttachments.length.toString() + ' 个')
          .fontSize(12).fontColor(ACCENT).width('100%')
      }
      TextArea({ text: this.editMessage, placeholder: '修改这条消息' })
        .backgroundColor(SURFACE).fontColor(INK).fontSize(16).borderRadius(12).placeholderColor(PLACEHOLDER)
        .height(composerHeight(this.editMessage, this.widthVp - 38)).maxLength(12000)
        .enabled(!this.busy).onChange((value: string) => { this.editMessage = value })
      Row({ space: 8 }) {
        Blank()
        if (this.busy) {
          LoadingProgress().width(18).height(18).color(ACCENT)
        }
        Button(this.busy ? '正在准备…' : '重新发送', { type: ButtonType.Normal })
          .fontSize(14).fontWeight(FontWeight.Medium).height(42).borderRadius(12)
          .backgroundColor(PRIMARY).fontColor(ON_PRIMARY)
          .enabled(!this.busy && !!this.editMessage.trim()).onClick(() => this.resendEdit())
      }.width('100%')
    }.padding({ left: 12, right: 12, top: 6, bottom: 9 }).width('100%').backgroundColor(CANVAS)
      .border({ width: 1, color: LINE }).borderRadius(20)
  }

  @Builder
  composer() {
    Column({ space: 5 }) {
      if (this.visionImages.length > 0) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.visionImages, (img: VisionImageData, index: number) => {
              Row({ space: 4 }) {
                Text('视觉图片 · ' + img.width.toString() + '×' + img.height.toString())
                  .fontSize(12).fontColor(ACCENT)
                PageIconButton({ glyph: $r('app.media.ha_close'),
                  label: '移除视觉图片',
                  available: !this.running && !this.busy,
                  main: false,
                  onActivate: () => this.removeVisionImage(index) })
              }.padding({ left: 8, right: 2 }).backgroundColor(SURFACE).borderRadius(10)
            }, (img: VisionImageData, index: number) => index.toString() + ':' + img.bytes.toString())
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
      }
      if (this.usesSandbox() && this.attachments.length) {
        Scroll() {
          Column({ space: 4 }) {
            ForEach(this.attachments, (path: string) => {
              Row({ space: 8 }) {
                Image($r('app.media.ha_file')).width(19).height(19).fillColor(ACCENT).accessibilityLevel('no')
                Text(displayFileName(path)).layoutWeight(1).fontSize(13).fontColor(INK).maxLines(3)
                PageIconButton({ glyph: $r('app.media.ha_close'),
                  label: '移除附件 ' + displayFileName(path),
                  available: !this.running && !this.busy,
                  main: false,
                  onActivate: () => this.removeAttachment(path) })
              }.width('100%').padding({ left: 9, right: 3 }).backgroundColor(SURFACE).borderRadius(10)
            }, (path: string) => path)
          }.width('100%')
        }.constraintSize({ maxHeight: this.heightVp < 540 ? 48 : 96 }).width('100%')
      }
      TextArea({ text: this.draft, placeholder: this.running ? '正在生成回答…' :
        (this.mobile ? '给 Hagent 发送消息' : '输入指令（Ctrl+Enter 发送 · 可从右侧工作区引用文件）') })
        .backgroundColor(Color.Transparent)
        .fontColor(INK).placeholderColor(PLACEHOLDER).fontSize(16)
        .height(this.mobile
          ? Math.min(this.heightVp < 440 ? 68 : 105, composerHeight(this.draft, this.widthVp - 30))
          : Math.min(132, Math.max(70, composerHeight(this.draft, Math.min(780, this.widthVp - 60)))))
        .maxLength(12000)
        .enabled(!this.running && !this.busy).padding({ left: 8, right: 8, top: 8, bottom: 4 })
        .onChange((value: string) => { this.draft = value })
        .onKeyEvent((event: KeyEvent) => {
          if (!this.mobile && event.type === KeyType.Down && (event.keyCode === 2054 || event.keyCode === 2119) &&
            event.getModifierKeyState && event.getModifierKeyState(['Ctrl'])) {
            void this.send(false)
          }
        })
      Row({ space: 8 }) {
        if (this.mobile) {
          PageIconButton({ glyph: $r('app.media.ha_plus'),
            label: '打开手机工具',
            available: !this.busy && this.ready && !this.running,
            main: false,
            onActivate: () => this.openUtility('quick-tools') })
          if (this.capabilities().supportsOcrCapture) {
            PageIconButton({ glyph: this.voiceListening ? $r('app.media.ha_stop') : $r('app.media.ha_speak'),
              label: this.voiceListening ? '停止听写' : '语音输入',
              available: !this.busy && this.ready && !this.running,
              main: this.voiceListening,
              onActivate: () => { void this.toggleVoiceInput() } })
          }
          if (!this.running && (this.draft || this.attachments.length)) {
            PageIconButton({ glyph: $r('app.media.ha_clear'),
              label: '清空草稿',
              available: !this.busy,
              main: false,
              onActivate: () => {
                this.dismissKeyboard()
                this.discardDraft = true
              } })
          }
          Blank()
          if (this.running) {
            PageIconButton({ glyph: $r('app.media.ha_stop'), label: '停止生成', available: true, main: true, onActivate: () => this.stop() })
          } else if (this.configured) {
            PageIconButton({ glyph: $r('app.media.ha_send'),
              label: '发送消息',
              available: (!!this.draft.trim() || this.visionImages.length > 0) && !this.busy && this.ready,
              main: true,
              onActivate: () => this.send(false) })
          }
        } else {
          PageIconButton({ glyph: $r('app.media.ha_plus'),
            label: '打开快捷工具与技能',
            available: !this.busy && this.ready && !this.running,
            main: false,
            onActivate: () => this.openUtility('quick-tools') })
          Text(this.workspace.uri.startsWith('file://') ? ('工作区：' + this.folder) :
            (this.formFactor === 'tablet' ? '会话沙箱（点击可挂载文件夹）' : '选择工作区目录'))
            .fontColor(ACCENT).fontSize(13).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1).onClick(() => this.choose())
          if (!this.running && (this.draft || this.attachments.length)) {
            PageTextButton({ label: '清空', available: !this.busy, mobile: false, subtle: true, onActivate: () => {
              if (this.attachments.length) this.discardDraft = true
              else this.draft = ''
            } })
          }
          if (this.running) {
            PageTextButton({ label: '停止', main: true, mobile: this.mobile, onActivate: () => this.stop() })
          } else {
            PageTextButton({ label: this.configured ? '发送  ↑' : '配置模型',
              available: !this.busy && this.ready && (!this.configured || !!this.draft.trim() || this.visionImages.length > 0),
              main: true,
              mobile: this.mobile,
              onActivate: () => this.send(false) })
          }
        }
      }.width('100%')
    }.padding({ left: 8, right: 8, top: 4, bottom: 4 }).border({ width: 1, color: $r('app.color.theme_control_line') })
      .borderRadius(this.mobile ? 21 : 16).backgroundColor($r('app.color.theme_panel')).width('100%')
  }

  @Builder
  chat() {
    Column({ space: 8 }) {
      this.header()
      if (!this.mobile) { Divider().color(LINE) }
      this.transcript()
      if (this.tip) { Text(this.tip).fontSize(13).fontColor($r('app.color.theme_warning')).width('100%') }
      if (this.canOpenPhoneInput() && this.phoneInputs.length > 0) {
        Row({ space: 1 }) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 8 }) {
              Image(this.phoneInputs[0]?.kind === 'share' ? $r('app.media.ha_share') : $r('app.media.ha_link'))
                .width(18).height(18).fillColor(ACCENT).accessibilityLevel('no')
              Text(this.queuedPhoneHint()).layoutWeight(1).fontSize(14).fontColor(ACCENT)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.phoneInputs.length > 1) {
                Text(this.phoneInputs.length.toString() + ' 项').fontSize(12).fontColor(MUTED)
              }
            }.width('100%')
          }.layoutWeight(1).height(44).padding({ left: 10, right: 4 }).backgroundColor(Color.Transparent)
            .onClick(() => this.openQueuedPhoneInput())
          PageIconButton({ glyph: $r('app.media.ha_close'),
            label: '丢弃这项外部内容',
            available: true,
            main: false,
            onActivate: () => this.skipQueuedPhoneInput() })
        }.width('100%').borderRadius(12).backgroundColor(SURFACE)
        if (this.phoneInboxFull) {
          Text('待审阅列表已满，稍后可重新分享其他内容。').fontSize(12).fontColor(MUTED).width('100%')
        }
      }
      if (this.usesSandbox() && this.discardDraft) {
        Column({ space: 8 }) {
          Text('当前草稿尚未发送。放弃会移除待发附件副本。').fontSize(14).fontColor(INK).width('100%')
          Row({ space: 10 }) {
            PageTextButton({ label: '继续编辑', main: false, mobile: this.mobile, onActivate: () => { this.discardDraft = false } })
            PageTextButton({ label: '放弃草稿', main: true, mobile: this.mobile, onActivate: () => this.dropDraft() })
          }.width('100%')
        }.width('100%').padding(12).backgroundColor($r('app.color.theme_warning_surface')).borderRadius(12)
      }
      if (this.pending) {
        this.approval()
      } else if (!this.running && this.scope && this.scope !== this.currentScope()) {
        if (this.matchingProfile()) {
          Button('切回 ' + (this.matchingProfile()?.name ?? '') + ' 继续', { type: ButtonType.Normal })
            .fontColor(ON_PRIMARY).backgroundColor(PRIMARY).height(40).borderRadius(10).enabled(!this.busy)
            .onClick(() => { const profile = this.matchingProfile(); if (profile) this.selectProfile(profile.id) })
        } else if (this.mobile && (this.draft.trim() || this.attachments.length)) {
          Text('此会话无法继续。清空草稿后可以切换会话。').fontSize(13).fontColor(MUTED).width('100%')
          PageTextButton({ label: '清空草稿', main: false, mobile: this.mobile, onActivate: () => { this.discardDraft = true } })
        }
        PageTextButton({ label: this.mobile ? '新建对话' : '新建任务', main: true, mobile: this.mobile, onActivate: () => this.newTask() })
      } else if (this.editIndex >= 0) {
        this.editComposer()
      } else {
        this.composer()
      }
      if (!this.mobile || (this.heightVp >= 465 && (!this.turns.length || this.attachments.length || this.offline))) {
      Text(this.offline ? '离线示例仅在本机运行。' : !this.configured ? '草稿保存在当前页面，连接模型后可发送。' :
        this.chatOnly ? '纯对话模式  ·  模型工具已停用。' : this.mobile ?
          '附件读取内容会发送给模型，生成文件保存在本机。' : '对话及工具读取的内容会发送至所选模型。写入和网页请求需逐次确认。')
        .fontColor(MUTED).fontSize(11).lineHeight(15).textAlign(TextAlign.Center).width('100%')
      }
    }.height('100%').layoutWeight(1).padding({ left: this.mobile ? 16 : 22, right: this.mobile ? 16 : 22,
      top: this.mobile ? 6 : 14, bottom: this.mobile ? 8 : 15 })
  }
  private focusSearchShortcut(): void {
    if (!this.capabilities().supportsSplitSidebar) {
      this.panel = 'menu'
    }
    setTimeout(() => {
      try { this.getUIContext().getFocusController().requestFocus('sidebar-search-input') } catch (_) {}
    }, 30)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Row() {
        if (this.capabilities().supportsSplitSidebar) { this.sidebar() }
        this.chat()
        if (this.capabilities().supportsSplitCanvas) { this.canvasSidebar(false) }
      }.width('100%').height('100%').backgroundColor(CANVAS)

      if (this.panel === 'settings') {
        SettingsOverlay({
          mobile: this.mobile,
          usesSandbox: this.usesSandbox(),
          busy: this.busy,
          testing: this.testing,
          editProfileId: this.editProfileId,
          originalName: this.originalName,
          originalUrl: this.originalUrl,
          editName: this.editName,
          editUrl: this.editUrl,
          editModel: this.editModel,
          editKey: this.editKey,
          editSearch: this.editSearch,
          editChatOnly: this.editChatOnly,
          credentialSaved: this.credentialSaved,
          settingsTip: this.settingsTip,
          discardSettings: this.discardSettings,
          confirmProfileDelete: this.confirmProfileDelete,
          confirmClear: this.confirmClear,
          modelChoices: this.modelChoices,
          filteredChoices: this.filteredModels(),
          modelFilter: this.modelFilter,
          appearance: this.appearance,
          appearanceTip: this.appearanceTip,
          onBack: () => { this.back() },
          onCancelDiscard: () => { this.discardSettings = false },
          onConfirmDiscard: () => { this.discardSettings = false; this.editKey = ''; this.panel = this.settingsSource },
          onSelectAppearance: (mode: AppearanceMode) => { this.selectAppearance(mode) },
          onChangeName: (value: string) => { this.editName = value; this.settingsTip = '' },
          onEditAddress: (address: string, model: string) => { this.editAddress(address, model) },
          onChangeKey: (value: string) => { this.editKey = value; this.resetModelChoices() },
          onClearKey: () => { void this.clearKey() },
          onFetchModels: () => { void this.fetchModelChoices() },
          onChangeModel: (value: string) => { this.editModel = value; this.settingsTip = '' },
          onChangeModelFilter: (value: string) => { this.modelFilter = value },
          onPickModelChoice: (id: string) => {
            this.editModel = id
            this.resetModelChoices()
            this.dismissKeyboard()
          },
          onCloseModelChoices: () => { this.resetModelChoices() },
          onChangeChatOnly: (on: boolean) => { this.editChatOnly = on; this.settingsTip = '' },
          onChangeSearch: (value: string) => { this.editSearch = value },
          onRequestDeleteProfile: (confirm: boolean) => {
            if (!this.busy) {
              this.confirmProfileDelete = confirm
              if (confirm) this.confirmClear = false
            }
          },
          onDeleteProfile: () => { void this.deleteProfile() },
          onRequestClearTasks: (confirm: boolean) => {
            if (!this.busy) {
              this.confirmClear = confirm
              if (confirm) this.confirmProfileDelete = false
            }
          },
          onClearTasks: () => { void this.clearTasks() },
          onSaveConfig: (testOnly: boolean) => { void this.saveConfig(testOnly) }
        })
      } else if (this.panel === 'profiles') {
        ProfilePicker({ profiles: this.profiles, activeId: this.profileId, mobile: this.mobile,
          onSelect: (id: string) => this.selectProfile(id), onEdit: (id: string) => this.settings(id),
          onAdd: () => this.settings(''), onSettings: () => this.settings(), onDismiss: () => { this.panel = this.profileSource } })
      } else if (this.panel === 'todos') {
        Column() {
          TodoPanel({ items: this.todoItems, initialText: this.todoInitialText, busy: this.busy,
            onClose: () => this.closeUtility(), onAdd: (items: string[]) => this.addTodoItems(items),
            onToggle: (id: number, done: boolean) => this.updateTodos('toggle', id, done),
            onDelete: (id: number) => this.updateTodos('delete', id), onClearDone: () => this.updateTodos('clear'),
            onCalendar: (title: string, due?: number) => this.openSystemCalendar(title, due), onShare: (text: string) => this.sharePhoneText(text)
          }).layoutWeight(1)
          if (this.todoLoadError) {
            Text(this.todoLoadError).width('100%').fontSize(13).fontColor($r('app.color.theme_warning'))
              .padding({ left: 17, right: 17, top: 5, bottom: 9 })
          }
        }.width('100%').height('100%').backgroundColor(CANVAS)
      } else if (this.panel === 'skills') {
        SkillPanel({
          configured: !!this.configured,
          chatOnly: this.chatOnly,
          formFactor: this.formFactor,
          hasDirectoryWorkspace: this.workspace.uri.startsWith('file://'),
          onAction: (key: string) => this.homeAction(key),
          onPrompt: (prompt: string) => this.setSuggestedDraft(prompt),
          onClose: () => this.closeUtility()
        })
      } else if (this.panel === 'intake' && this.intakeInput) {
        Column() {
          IntakePanel({ text: this.intakeInput?.text ?? '', source: this.intakeInput?.kind ?? 'share',
            onClose: () => this.closeUtility(), onInsert: (text: string) => this.insertPhoneText(text) }).layoutWeight(1)
          if (this.intakeError) {
            Column({ space: 5 }) {
              Text(this.intakeError).width('100%').fontSize(13).fontColor($r('app.color.theme_warning'))
              PageTextButton({ label: '放回待审阅列表', main: false, mobile: this.mobile, onActivate: () => this.deferIntake() })
            }.width('100%').padding({ left: 17, right: 17, bottom: 12 })
          }
        }.width('100%').height('100%').backgroundColor(CANVAS)
      } else if (this.panel === 'ocr-confirm') {
        OcrConfirmSheet({
          busy: this.busy,
          sharedImage: !!this.sharedImageUri,
          canUseVision: !!this.configured,
          onPick: () => { void this.recognizePhoneImage() },
          onPickVision: () => { void this.addVisionImage() },
          onDismiss: () => { this.sharedImageUri = ''; this.closeUtility() }
        })
      } else if (this.panel === 'message-actions') {
        MessageActionsSheet({
          mobile: this.mobile,
          speaking: this.speakingIndex === this.messageActionIndex,
          canEdit: this.mayEdit(this.messageActionIndex),
          canRegenerate: this.mayRegenerate(this.messageActionIndex),
          onCommand: (action: string) => this.messageCommand(action),
          onDismiss: () => { this.back() }
        })
      } else if (this.panel === 'quick-tools') {
        QuickToolsSheet({
          mobile: this.mobile,
          supportsOcr: this.capabilities().supportsOcrCapture,
          supportsAttachments: this.capabilities().supportsAttachments,
          supportsDirectory: this.capabilities().supportsDirectoryWorkspace,
          canAddFiles: this.configured !== '' && !this.chatOnly && (!this.scope || this.scope === this.currentScope()),
          canRunDemo: !this.draft.trim() && !this.attachments.length && (this.usesSandbox() || !!this.folder),
          voiceActive: this.voiceListening,
          canUseVision: !!this.configured,
          hasSessionContent: this.turns.length > 0,
          busy: this.busy,
          onAction: (action: string) => this.homeAction(action),
          onDismiss: () => { this.back() }
        })
      } else if (this.panel === 'profile-change') {
        ProfileChangeSheet({
          target: this.profileChangeTarget,
          canContinue: this.profileCanContinue,
          mobile: this.mobile,
          busy: this.busy,
          onFinish: (continueChat: boolean) => { void this.finishProfileChange(continueChat) },
          onCancel: () => this.cancelProfileChange()
        })
      } else if (this.panel === 'preview') {
        Column({ space: 14 }) {
          Row({ space: 12 }) {
            Text(this.artifact).fontSize(18).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            PageTextButton({ label: '返回', main: false, mobile: this.mobile, onActivate: () => { this.back() } })
          }.width('100%')
          if (this.workspace.uri.startsWith('mobile:')) {
            PageTextButton({ label: '另存到系统文件', main: true, mobile: this.mobile, onActivate: () => this.exportArtifact() })
          }
          Text('本地预览  ·  最多显示一万五千字符').fontSize(13).fontColor(MUTED).width('100%')
          Scroll() {
            Text(this.artifactText).fontSize(15).fontColor(INK).lineHeight(25).width('100%').copyOption(CopyOptions.LocalDevice)
          }.width('100%').layoutWeight(1).align(Alignment.TopStart)
        }.padding(this.mobile ? 18 : 28).height('100%').width('100%').backgroundColor(CANVAS)
      } else if (this.panel === 'menu' || this.panel === 'log') {
        Row() {
          if (this.panel === 'menu') { this.sidebar() }
          Blank().height('100%').onClick(() => { this.back() })
          if (this.panel === 'log') { this.canvasSidebar(true) }
        }.height('100%').width('100%').backgroundColor($r('app.color.theme_scrim'))
      }
      if (this.phoneStatus) {
        Row({ space: 9 }) {
          LoadingProgress().width(20).height(20).color(ACCENT)
          Text(this.phoneStatus).fontColor(INK).fontSize(14)
        }.padding(14).backgroundColor($r('app.color.theme_panel')).borderRadius(15)
          .border({ width: 1, color: LINE }).align(Alignment.Center).hitTestBehavior(HitTestMode.None)
      }
      if (this.taskAction) {
        TaskManageSheet({
          mobile: this.mobile,
          usesSandbox: this.usesSandbox(),
          action: this.taskAction,
          title: this.taskActionTitle,
          taskName: this.taskName,
          tip: this.taskActionTip,
          deleted: this.taskDeleted,
          pinned: this.taskPinned,
          busy: this.busy,
          onChangeAction: (action: string) => { this.taskAction = action },
          onChangeName: (value: string) => { this.taskName = value; this.taskActionTip = '' },
          onPin: () => { void this.pinTask() },
          onRename: () => { void this.renameTask() },
          onDelete: () => { void this.deleteTask() },
          onClose: () => this.closeTaskActions()
        })
      }
      if (this.shareRecoveryText) {
        ShareRecoverySheet({
          message: this.shareRecoveryMessage,
          onClose: (copy: boolean) => this.closeShareRecovery(copy)
        })
      }
    }.width('100%').height('100%')
      .keyboardShortcut('K', [ModifierKey.CTRL], () => {
        if (!this.mobile) this.focusSearchShortcut()
      })
      .keyboardShortcut(FunctionKey.ESC, [], () => {
        if (this.running) this.stop()
        else this.back()
      })
      .onAreaChange((oldArea: Area, area: Area) => {
        this.widthVp = Number(area.width)
        this.heightVp = Number(area.height)
      })
  }
}

