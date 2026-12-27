import { FormFactor, SkillTemplate, templatesForDevice } from '../platform/DeviceProfile'
import { TodoItem } from '../platform/History'
import { PHONE_TEXT_LIMIT } from '../platform/PhoneInput'
import { checklistParts, makeIntakeDraft, parseTodoDraft } from './PhonePanelText'

const CANVAS = $r('app.color.theme_canvas')
const PANEL = $r('app.color.theme_panel')
const SURFACE = $r('app.color.theme_surface')
const INK = $r('app.color.theme_ink')
const MUTED = $r('app.color.theme_muted')
const ACCENT = $r('app.color.theme_accent')
const PRIMARY = $r('app.color.theme_primary')
const ON_PRIMARY = $r('app.color.theme_on_primary')
const LINE = $r('app.color.theme_line')
const DANGER = $r('app.color.theme_danger')

@ComponentV2
struct PanelIcon {
  @Param icon: Resource = $r('app.media.ha_back')
  @Param label: string = ''
  @Param color: Resource = INK
  @Param available: boolean = true
  @Event onActivate: () => void = () => {}

  build() {
    Button({ type: ButtonType.Normal }) {
      Image(this.icon).width(20).height(20).fillColor(this.color).accessibilityLevel('no')
    }.width(44).height(44).padding(0).borderRadius(14).backgroundColor(Color.Transparent)
      .accessibilityText(this.label).enabled(this.available).onClick(() => this.onActivate())
  }
}

@ComponentV2
struct PanelButton {
  @Param title: string = ''
  @Param primary: boolean = false
  @Param available: boolean = true
  @Event onActivate: () => void = () => {}

  build() {
    Button(this.title, { type: ButtonType.Normal }).height(46).width('100%')
      .padding({ left: 9, right: 9 }).fontSize(14).fontWeight(FontWeight.Medium).borderRadius(14)
      .backgroundColor(this.primary ? PRIMARY : SURFACE).fontColor(this.primary ? ON_PRIMARY : INK)
      .enabled(this.available).onClick(() => this.onActivate())
  }
}

@ComponentV2
struct PanelHeader {
  @Param title: string = ''
  @Event onClose: () => void = () => {}

  build() {
    Row({ space: 5 }) {
      PanelIcon({ label: '返回', onActivate: () => this.onClose() })
      Text(this.title).fontSize(21).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
    }.constraintSize({ minHeight: 56 }).width('100%').padding({ left: 8, right: 16 })
  }
}

@ComponentV2
export struct TodoPanel {
  @Param items: TodoItem[] = []
  @Param initialText: string = ''
  @Param busy: boolean = false
  @Event onClose: () => void = () => {}
  @Event onAdd: (items: string[]) => Promise<string> = async () => ''
  @Event onToggle: (id: number, done: boolean) => void = () => {}
  @Event onDelete: (id: number) => void = () => {}
  @Event onClearDone: () => void = () => {}
  @Event onCalendar: (title: string, due?: number) => void = () => {}
  @Event onShare: (text: string) => void = () => {}

  @Local composing: boolean = false
  @Local saving: boolean = false
  @Local draft: string = ''
  @Local error: string = ''
  @Local confirmId: number = 0
  @Local confirmClear: boolean = false
  @Local shareParts: string[] = []

  aboutToAppear(): void {
    this.draft = this.initialText
    this.composing = Boolean(this.initialText.trim())
  }

  private active(): boolean {
    return !this.busy && !this.saving
  }

  private async add(): Promise<void> {
    if (!this.active()) return
    const draft = parseTodoDraft(this.draft)
    this.error = draft.error
    if (draft.error) return
    this.saving = true
    try {
      this.error = await this.onAdd(draft.items)
      if (!this.error) {
        this.draft = ''
        this.composing = false
      }
    } catch (_) {
      this.error = '无法保存待办，请重试。'
    } finally {
      this.saving = false
    }
  }

  private showShare(): void {
    if (!this.active()) return
    const parts = checklistParts(this.items)
    this.shareParts = parts.length > 1 ? parts : []
    if (parts.length === 1) {
      this.onShare(parts[0])
    }
  }

  private sharePart(index: number): void {
    const part = this.shareParts[index]
    if (this.active() && part) this.onShare(part)
  }

  private formatDue(due: number): string {
    const d = new Date(due)
    const pad = (n: number): string => n < 10 ? '0' + n.toString() : n.toString()
    return d.getFullYear().toString() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) +
      ' ' + pad(d.getHours()) + ':' + pad(d.getMinutes())
  }

  private toggle(item: TodoItem): void {
    if (!this.active()) return
    this.confirmId = 0
    this.confirmClear = false
    this.onToggle(item.id, !item.done)
  }

  @Builder
  shareChoices() {
    Column({ space: 3 }) {
      Row() {
        Text('清单较长，请选择要分享的段落。')
          .fontColor(INK).fontSize(13).lineHeight(19).layoutWeight(1)
        PanelIcon({ icon: $r('app.media.ha_close'), label: '关闭分段分享', color: MUTED,
          onActivate: () => { this.shareParts = [] } })
      }.width('100%')
      Row({ space: 5 }) {
        ForEach(this.shareParts, (part: string, index: number) => {
          PanelButton({ title: '第 ' + (index + 1).toString() + ' 段', available: this.active(),
            onActivate: () => this.sharePart(index) }).layoutWeight(1)
        }, (part: string, index: number): string => index.toString())
      }.width('100%')
    }.width('100%').constraintSize({ maxWidth: 540 }).padding({ left: 17, right: 17, bottom: 8 })
  }

  @Builder
  editor() {
    Column({ space: 9 }) {
      Text('新增待办').fontColor(INK).fontSize(16).fontWeight(FontWeight.Bold).width('100%')
      Text('每行一项，每项最多 200 个字符，每次最多 30 项。')
        .fontColor(MUTED).fontSize(13).lineHeight(19).width('100%')
      TextArea({ text: this.draft, placeholder: '例如：确认周会时间' }).width('100%').height(112)
        .fontSize(15).fontColor(INK).placeholderColor($r('app.color.theme_placeholder'))
        .wordBreak(WordBreak.BREAK_WORD)
        .backgroundColor(SURFACE).borderRadius(12).padding(12).enabled(this.active())
        .accessibilityText('待办文本，每行一项')
        .onChange((value: string) => {
          this.draft = value
          this.error = ''
        })
      if (this.error) {
        Text(this.error).fontColor(DANGER).fontSize(13).lineHeight(19).width('100%')
      }
      Row({ space: 8 }) {
        PanelButton({ title: '收起', available: this.active(), onActivate: () => { this.composing = false } })
          .layoutWeight(1)
        PanelButton({ title: this.saving ? '保存中' : '保存待办', primary: true,
          available: this.active(), onActivate: () => { this.add() } }).layoutWeight(1)
      }.width('100%')
    }.width('100%').padding(14).backgroundColor(PANEL)
      .border({ width: 1, color: LINE, radius: 18 })
  }

  @Builder
  confirm(title: string, accept: () => void) {
    Column({ space: 7 }) {
      Text(title).width('100%').fontColor(DANGER).fontSize(14).fontWeight(FontWeight.Medium)
      Row({ space: 8 }) {
        PanelButton({ title: '取消', available: this.active(), onActivate: () => {
          this.confirmId = 0
          this.confirmClear = false
        } }).layoutWeight(1)
        Button('确认删除', { type: ButtonType.Normal }).height(46).layoutWeight(1).padding(0)
          .fontSize(14).fontWeight(FontWeight.Medium).borderRadius(14)
          .backgroundColor($r('app.color.theme_danger_primary')).fontColor($r('app.color.theme_on_danger'))
          .enabled(this.active()).onClick(accept)
      }.width('100%')
    }.width('100%').padding(12).borderRadius(12).backgroundColor(SURFACE)
  }

  @Builder
  todo(item: TodoItem) {
    Column({ space: 2 }) {
      Row() {
        Button({ type: ButtonType.Normal }) {
          Stack({ alignContent: Alignment.Center }) {
            if (item.done) {
              Image($r('app.media.ha_check')).width(16).height(16)
                .fillColor(ON_PRIMARY).accessibilityLevel('no')
            }
          }.width(22).height(22).backgroundColor(item.done ? PRIMARY : Color.Transparent)
            .border({ width: 1, color: item.done ? PRIMARY : MUTED, radius: 7 })
        }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText((item.done ? '标为未完成，' : '标为已完成，') + item.text)
          .accessibilitySelected(item.done).enabled(this.active())
          .onClick(() => this.toggle(item))
        Column({ space: 2 }) {
          Text(item.text).fontSize(15).lineHeight(21)
            .fontColor(item.done ? MUTED : INK).wordBreak(WordBreak.BREAK_WORD)
            .decoration({ type: item.done ? TextDecorationType.LineThrough : TextDecorationType.None, color: MUTED })
          if (item.due !== undefined && item.due > 0) {
            Text('截止 ' + this.formatDue(item.due))
              .fontSize(11)
              .fontColor(!item.done && item.due < Date.now() ? DANGER : MUTED)
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start).padding({ top: 11, bottom: 11 })
        PanelIcon({ icon: $r('app.media.ha_calendar'), label: '设日程，' + item.text, color: ACCENT,
          available: this.active(), onActivate: () => this.onCalendar(item.text, item.due) })
        PanelIcon({ icon: $r('app.media.ha_trash'), label: '删除，' + item.text, color: MUTED,
          available: this.active(), onActivate: () => {
          this.confirmClear = false
          this.confirmId = item.id
        } })
      }.width('100%').constraintSize({ minHeight: 48 })
      if (this.confirmId === item.id) {
        this.confirm('删除这项待办？', () => {
          if (!this.active()) return
          this.confirmId = 0
          this.onDelete(item.id)
        })
      }
    }.width('100%')
  }

  @Builder
  group(done: boolean) {
    Column({ space: 7 }) {
      Row() {
        Text(done ? '已完成' : '未完成').fontSize(16).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
        if (done) {
          Button('清空已完成', { type: ButtonType.Normal }).height(44).padding({ left: 9, right: 0 })
            .backgroundColor(Color.Transparent).fontSize(13).fontColor(DANGER).enabled(this.active())
            .onClick(() => {
              this.confirmId = 0
              this.confirmClear = true
            })
        }
      }.width('100%')
      if (done && this.confirmClear) {
        this.confirm('删除所有已完成的待办？', () => {
          if (!this.active()) return
          this.confirmClear = false
          this.onClearDone()
        })
      }
      Column() {
        ForEach(this.items.filter((item: TodoItem): boolean => item.done === done), (item: TodoItem, index: number) => {
          if (index > 0) {
            Divider().width('100%').color(LINE)
          }
          this.todo(item)
        }, (item: TodoItem, index: number): string => item.id.toString() + (index === 0 ? ':first' : ''))
      }.width('100%').padding({ left: 3, right: 3, top: 2, bottom: 2 })
        .backgroundColor(PANEL).border({ width: 1, color: LINE, radius: 16 })
    }.width('100%')
  }

  build() {
    Column() {
      Row({ space: 5 }) {
        PanelIcon({ label: '返回', onActivate: () => this.onClose() })
        Text('我的待办').fontColor(INK).fontSize(21).fontWeight(FontWeight.Bold).layoutWeight(1)
        PanelIcon({ icon: $r('app.media.ha_share'), label: '分享清单', color: ACCENT,
          available: this.items.length > 0 && this.active(), onActivate: () => this.showShare() })
      }.height(56).width('100%').padding({ left: 8, right: 12 })
      if (this.shareParts.length > 1) {
        this.shareChoices()
      }
      Scroll() {
        Column({ space: 15 }) {
          Text('待办保存在这台手机上，勾选即可标记完成。')
            .fontColor(MUTED).fontSize(14).lineHeight(21).width('100%')
          if (this.composing) {
            this.editor()
          } else {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 8 }) {
                Image($r('app.media.ha_plus')).width(19).height(19).fillColor(ACCENT).accessibilityLevel('no')
                Text(this.draft ? '继续编辑待办' : '新增待办').fontColor(ACCENT).fontSize(15)
                  .fontWeight(FontWeight.Medium)
              }.width('100%')
            }.height(48).width('100%').padding({ left: 13, right: 13 }).borderRadius(15)
              .backgroundColor($r('app.color.theme_icon_surface')).enabled(this.active())
              .onClick(() => {
                this.composing = true
                this.confirmId = 0
                this.confirmClear = false
              })
          }
          if (this.items.some((item: TodoItem): boolean => !item.done)) {
            this.group(false)
          }
          if (this.items.some((item: TodoItem): boolean => item.done)) {
            this.group(true)
          }
          if (this.items.length === 0 && !this.composing) {
            Column({ space: 7 }) {
              Image($r('app.media.ha_todo')).width(30).height(30).fillColor(ACCENT).accessibilityLevel('no')
              Text(this.busy ? '正在读取待办' : '清单还是空的').fontColor(INK).fontSize(16)
                .fontWeight(FontWeight.Medium)
            }.width('100%').padding({ top: 26, bottom: 22 })
          }
        }.width('100%').constraintSize({ maxWidth: 540 }).alignItems(HorizontalAlign.Start)
          .padding({ top: 8, bottom: 24, left: 17, right: 17 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
    }.width('100%').height('100%').backgroundColor(CANVAS)
  }
}



@ComponentV2
export struct SkillPanel {
  @Param configured: boolean = false
  @Param chatOnly: boolean = false
  @Param formFactor: FormFactor = 'phone'
  @Param hasDirectoryWorkspace: boolean = false
  @Event onAction: (key: string) => void = () => {}
  @Event onPrompt: (prompt: string) => void = () => {}
  @Event onClose: () => void = () => {}

  @Computed
  get templates(): SkillTemplate[] {
    return templatesForDevice(this.formFactor, this.configured, this.chatOnly, this.hasDirectoryWorkspace)
  }

  @Builder
  tool(key: string, title: string, details: string, icon: Resource) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Stack({ alignContent: Alignment.Center }) {
          Image(icon).width(20).height(20).fillColor(ACCENT).accessibilityLevel('no')
        }.width(34).height(34).borderRadius(11).backgroundColor($r('app.color.theme_icon_surface'))
        Column({ space: 3 }) {
          Text(title).fontColor(INK).fontSize(15).fontWeight(FontWeight.Medium).width('100%')
          Text(details).fontColor(MUTED).fontSize(12).lineHeight(17).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Image($r('app.media.ha_chevron')).width(16).height(16).fillColor(ACCENT).accessibilityLevel('no')
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 59 }).backgroundColor(Color.Transparent)
      .padding({ left: 11, right: 10, top: 6, bottom: 6 })
      .accessibilityText(title + '，' + details).onClick(() => this.onAction(key))
  }

  @Builder
  example(title: string, summary: string, draft: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(title).fontColor(INK).fontSize(15).fontWeight(FontWeight.Medium).lineHeight(21).width('100%')
          Text(summary).fontColor(MUTED).fontSize(12).lineHeight(17).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Image($r('app.media.ha_arrow_out')).width(16).height(16).fillColor(ACCENT).accessibilityLevel('no')
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 54 }).padding({ left: 12, right: 11, top: 7, bottom: 7 })
      .backgroundColor(Color.Transparent).onClick(() => this.onPrompt(draft))
  }

  build() {
    Column() {
      PanelHeader({ title: '技能与工具', onClose: () => this.onClose() })
      Scroll() {
        Column({ space: 17 }) {
          Column({ space: 8 }) {
            Text(this.formFactor === 'phone' ? '手机工具' : this.formFactor === 'tablet' ? '平板双模工具' : '桌面工作台工具')
              .fontColor(INK).fontSize(16).fontWeight(FontWeight.Bold).width('100%')
            Column() {
              if (this.formFactor !== '2in1') {
                this.tool('ocr', '图片提字', '从选中的照片或截图提取文字', $r('app.media.ha_scan'))
                Divider().color(LINE)
              }
              this.tool('todos', '我的待办', '在本机查看、勾选和管理清单', $r('app.media.ha_todo'))
              Divider().color(LINE)
              this.tool('calendar', '系统日程', '打开系统日历填写日程', $r('app.media.ha_calendar'))
              if (this.configured && !this.chatOnly && (this.formFactor === 'phone' || (this.formFactor === 'tablet' && !this.hasDirectoryWorkspace))) {
                Divider().color(LINE)
                this.tool('files', '添加附件', '选取本轮对话需要的文件副本', $r('app.media.ha_file'))
              }
              if (this.formFactor !== 'phone') {
                Divider().color(LINE)
                this.tool('workspace', this.hasDirectoryWorkspace ? '切换工作区目录' : '选择工作区目录',
                  '挂载本地文件夹以启用多文件检索与并排画布', $r('app.media.ha_menu'))
              }
              Divider().color(LINE)
              if (this.configured) {
                this.tool('models', '模型配置', '管理服务、模型与密钥', $r('app.media.ha_settings'))
              } else {
                this.tool('models', '连接模型', '选择自己的服务和模型', $r('app.media.ha_settings'))
              }
            }.width('100%').backgroundColor(PANEL).border({ width: 1, color: LINE, radius: 17 })
          }.width('100%')
          Column({ space: 8 }) {
            Text('场景技能模板').fontColor(INK).fontSize(16).fontWeight(FontWeight.Bold).width('100%')
            Text(this.configured ? '按当前设备形态智能筛选，点选后可在草稿里补充材料和要求。' : '点选模板可先写草稿，连接模型后再发送。')
              .fontColor(MUTED).fontSize(13).lineHeight(19).width('100%')
            Column() {
              ForEach(this.templates, (item: SkillTemplate, index: number) => {
                if (index > 0) {
                  Divider().color(LINE)
                }
                this.example(item.title, item.summary, item.prompt)
              }, (item: SkillTemplate) => item.id)
            }.width('100%').backgroundColor(PANEL).border({ width: 1, color: LINE, radius: 17 })
          }.width('100%')
        }.width('100%').constraintSize({ maxWidth: 560 })
          .padding({ top: 8, bottom: 24, left: 17, right: 17 }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
    }.width('100%').height('100%').backgroundColor(CANVAS)
  }
}

@ComponentV2
export struct IntakePanel {
  @Param text: string = ''
  @Param source: string = 'share'
  @Event onInsert: (text: string) => void = () => {}
  @Event onClose: () => void = () => {}

  @Local draft: string = ''
  @Local intent: string = ''
  @Local error: string = ''

  aboutToAppear(): void {
    this.draft = this.text
  }

  private insert(): void {
    const result = makeIntakeDraft(this.draft, this.intent, PHONE_TEXT_LIMIT)
    this.error = result.error
    if (!result.error) this.onInsert(result.text)
  }

  @Builder
  option(title: string, mode: string) {
    Button(title, { type: ButtonType.Normal }).height(44).layoutWeight(1)
      .borderRadius(11).padding({ left: 4, right: 4 }).backgroundColor(this.intent === mode ? PRIMARY : SURFACE)
      .fontSize(13).fontColor(this.intent === mode ? ON_PRIMARY : INK)
      .accessibilitySelected(this.intent === mode)
      .onClick(() => {
        this.intent = mode
        this.error = ''
      })
  }

  build() {
    Column() {
      PanelHeader({ title: this.source === 'ocr' ? '审阅提取文字' : '审阅分享内容', onClose: () => this.onClose() })
      Scroll() {
        Column({ space: 11 }) {
          Text('编辑后放入草稿，由你确认发送。')
            .fontColor(MUTED).fontSize(14).lineHeight(22).width('100%')
          Row() {
            Text('正文').fontColor(INK).fontSize(15).fontWeight(FontWeight.Bold).layoutWeight(1)
            Text(this.draft.length.toString() + ' / ' + PHONE_TEXT_LIMIT.toString()).fontSize(12)
              .fontColor(this.draft.length > PHONE_TEXT_LIMIT ? DANGER : MUTED)
          }.width('100%')
          TextArea({ text: this.draft, placeholder: '编辑要带入对话的文字' }).width('100%').height(186)
            .fontSize(15).fontColor(INK).placeholderColor($r('app.color.theme_placeholder'))
            .wordBreak(WordBreak.BREAK_WORD)
            .backgroundColor(PANEL).border({ width: 1, color: LINE, radius: 16 }).padding(13)
            .accessibilityText('外部内容正文')
            .onChange((value: string) => {
              this.draft = value
              this.error = ''
            })
          Text('在草稿中附上要求').fontColor(INK).fontSize(15).fontWeight(FontWeight.Bold).width('100%')
          Row({ space: 6 }) {
            this.option('仅正文', '')
            this.option('总结', 'summarize')
            this.option('翻成中文', 'translate')
          }.width('100%')
        }.width('100%').constraintSize({ maxWidth: 540 })
          .padding({ top: 8, bottom: 14, left: 17, right: 17 }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
      Column({ space: 7 }) {
        if (this.error) {
          Text(this.error).fontSize(13).lineHeight(19).fontColor(DANGER).width('100%')
        }
        Row({ space: 8 }) {
          PanelButton({ title: '取消', onActivate: () => this.onClose() }).layoutWeight(1)
          PanelButton({ title: '放入草稿', primary: true,
            available: this.draft.trim().length > 0, onActivate: () => this.insert() }).layoutWeight(1)
        }.width('100%')
      }.width('100%').constraintSize({ maxWidth: 540 })
        .padding({ left: 17, right: 17, top: 7, bottom: 12 })
    }.width('100%').height('100%').backgroundColor(CANVAS)
  }
}

