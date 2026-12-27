import { ModelProfile } from '../platform/Profiles'

const INK = $r('app.color.theme_ink')
const MUTED = $r('app.color.theme_muted')
const ACCENT = $r('app.color.theme_accent')
const PRIMARY = $r('app.color.theme_primary')
const ON_PRIMARY = $r('app.color.theme_on_primary')
const SURFACE = $r('app.color.theme_surface')
const PANEL = $r('app.color.theme_panel')
const CANVAS = $r('app.color.theme_canvas')
const PLACEHOLDER = $r('app.color.theme_placeholder')
const DANGER_PRIMARY = $r('app.color.theme_danger_primary')
const ON_DANGER = $r('app.color.theme_on_danger')

@ComponentV2
struct SheetIconButton {
  @Param glyph: Resource = $r('app.media.ha_close')
  @Param label: string = ''
  @Param available: boolean = true
  @Event onActivate: () => void = () => {}

  build() {
    Button({ type: ButtonType.Circle }) {
      Image(this.glyph).width(24).height(24).fillColor(INK)
        .objectFit(ImageFit.Contain).accessibilityLevel('no')
    }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
      .enabled(this.available).accessibilityText(this.label).onClick(() => this.onActivate())
  }
}

@ComponentV2
struct SheetMenuButton {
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
export struct ShareRecoverySheet {
  @Param message: string = ''
  @Event onClose: (copy: boolean) => void = () => {}

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column().width('100%').height('100%').backgroundColor($r('app.color.theme_scrim'))
        .onClick(() => this.onClose(false))
      Scroll() {
        Column({ space: 10 }) {
          Row() {
            Text('无法分享').fontSize(19).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
            SheetIconButton({ label: '关闭分享提示', onActivate: () => this.onClose(false) })
          }.width('100%')
          Text(this.message).fontSize(14).lineHeight(21).fontColor(MUTED).width('100%')
          SheetMenuButton({ glyph: $r('app.media.ha_copy'), label: '复制文字', main: true,
            onActivate: () => this.onClose(true) })
          SheetMenuButton({ glyph: $r('app.media.ha_close'), label: '取消',
            onActivate: () => this.onClose(false) })
        }.width('100%').padding(17)
      }.width('100%').constraintSize({ maxWidth: 480, maxHeight: '88%' }).align(Alignment.Top)
        .backgroundColor(PANEL).borderRadius(22)
    }.width('100%').height('100%')
  }
}

@ComponentV2
export struct MessageActionsSheet {
  @Param mobile: boolean = true
  @Param speaking: boolean = false
  @Param canEdit: boolean = false
  @Param canRegenerate: boolean = false
  @Event onCommand: (action: string) => void = () => {}
  @Event onDismiss: () => void = () => {}

  build() {
    Stack({ alignContent: this.mobile ? Alignment.Bottom : Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor($r('app.color.theme_scrim'))
        .onClick(() => this.onDismiss())
      Scroll() {
        Column({ space: 8 }) {
          Row() {
            Text('消息操作').fontSize(19).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
            SheetIconButton({ label: '关闭消息操作', onActivate: () => this.onDismiss() })
          }.width('100%')
          SheetMenuButton({ glyph: $r('app.media.ha_copy'), label: '复制文字',
            onActivate: () => this.onCommand('copy') })
          SheetMenuButton({ glyph: $r('app.media.ha_share'), label: '系统分享',
            onActivate: () => this.onCommand('share') })
          SheetMenuButton({ glyph: this.speaking ? $r('app.media.ha_stop') : $r('app.media.ha_speak'),
            label: this.speaking ? '停止朗读' : '朗读',
            onActivate: () => this.onCommand('speak') })
          SheetMenuButton({ glyph: $r('app.media.ha_todo'), label: '从消息提取待办',
            onActivate: () => this.onCommand('todo') })
          if (this.canEdit) {
            SheetMenuButton({ glyph: $r('app.media.ha_edit'), label: '编辑并重发',
              onActivate: () => this.onCommand('edit') })
          }
          if (this.canRegenerate) {
            SheetMenuButton({ glyph: $r('app.media.ha_retry'), label: '重新生成',
              onActivate: () => this.onCommand('retry') })
          }
        }.width('100%').padding({ top: 12, right: 19, bottom: 18, left: 19 })
      }.width('100%').constraintSize({ maxWidth: 460, maxHeight: '88%' }).align(Alignment.Top)
        .backgroundColor(PANEL).borderRadius(22)
    }.width('100%').height('100%')
  }
}

@ComponentV2
export struct OcrConfirmSheet {
  @Param busy: boolean = false
  @Param sharedImage: boolean = false
  @Param canUseVision: boolean = false
  @Event onPick: () => void = () => {}
  @Event onPickVision: () => void = () => {}
  @Event onDismiss: () => void = () => {}

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column().width('100%').height('100%').backgroundColor($r('app.color.theme_scrim'))
        .onClick(() => this.onDismiss())
      Column({ space: 10 }) {
        Row() {
          Text(this.sharedImage ? '处理分享的图片' : '图片提字').fontSize(19).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
          SheetIconButton({ label: '取消提字', available: !this.busy, onActivate: () => this.onDismiss() })
        }.width('100%')
        Text(this.sharedImage
          ? '选择本机提字（仅发送文字），或将去 EXIF 后的图片发给视觉模型。'
          : '从相册选择一张照片，识别完成后先审阅文字。')
          .width('100%').fontSize(14).lineHeight(21).fontColor(MUTED)
        SheetMenuButton({ glyph: $r('app.media.ha_scan'), label: '本机图片提字（仅发文字）',
          available: !this.busy, main: true, onActivate: () => this.onPick() })
        if (this.canUseVision) {
          SheetMenuButton({ glyph: $r('app.media.ha_file'), label: '发原图给视觉模型（识图表/自动去 EXIF）',
            available: !this.busy, onActivate: () => this.onPickVision() })
        }
      }.width('100%').constraintSize({ maxWidth: 480 })
        .backgroundColor(PANEL).borderRadius(22).padding(17)
    }.width('100%').height('100%')
  }
}

@ComponentV2
export struct QuickToolsSheet {
  @Param mobile: boolean = true
  @Param supportsOcr: boolean = true
  @Param supportsAttachments: boolean = true
  @Param supportsDirectory: boolean = false
  @Param canAddFiles: boolean = false
  @Param canRunDemo: boolean = false
  @Param voiceActive: boolean = false
  @Param canUseVision: boolean = false
  @Param hasSessionContent: boolean = false
  @Param busy: boolean = false
  @Event onAction: (action: string) => void = () => {}
  @Event onDismiss: () => void = () => {}

  build() {
    Stack({ alignContent: this.mobile ? Alignment.Bottom : Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor($r('app.color.theme_scrim'))
        .onClick(() => this.onDismiss())
      Scroll() {
        Column({ space: 8 }) {
          Row() {
            Text(this.mobile ? '手机工具' : '快捷工具与技能').fontSize(19).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
            SheetIconButton({ label: '关闭工具面板', onActivate: () => this.onDismiss() })
          }.width('100%')
          if (this.supportsOcr) {
            SheetMenuButton({ glyph: $r('app.media.ha_speak'), label: this.voiceActive ? '停止语音听写' : '语音输入',
              available: !this.busy, onActivate: () => this.onAction('voice') })
            SheetMenuButton({ glyph: $r('app.media.ha_scan'), label: '图片提字',
              available: !this.busy, onActivate: () => this.onAction('ocr') })
          }
          if (this.canUseVision) {
            SheetMenuButton({ glyph: $r('app.media.ha_file'), label: '发送视觉图片 (VLM)',
              available: !this.busy, onActivate: () => this.onAction('vision') })
          }
          SheetMenuButton({ glyph: $r('app.media.ha_todo'), label: '我的待办',
            available: !this.busy, onActivate: () => this.onAction('todos') })
          SheetMenuButton({ glyph: $r('app.media.ha_calendar'), label: '系统日程',
            available: !this.busy, onActivate: () => this.onAction('calendar') })
          if (this.supportsAttachments && this.canAddFiles) {
            SheetMenuButton({ glyph: $r('app.media.ha_file'), label: '添加附件',
              available: !this.busy, onActivate: () => this.onAction('files') })
          }
          if (this.supportsDirectory) {
            SheetMenuButton({ glyph: $r('app.media.ha_menu'), label: '选择本地工作区目录',
              available: !this.busy, onActivate: () => this.onAction('workspace') })
          }
          if (this.hasSessionContent) {
            SheetMenuButton({ glyph: $r('app.media.ha_export'), label: '导出跨端任务包 (.hagent.zip)',
              available: !this.busy, onActivate: () => this.onAction('export-bundle') })
          }
          SheetMenuButton({ glyph: $r('app.media.ha_file'), label: '导入跨端任务包 (.hagent.zip)',
            available: !this.busy, onActivate: () => this.onAction('import-bundle') })
          SheetMenuButton({ glyph: $r('app.media.ha_skills'), label: '全部技能与模板',
            available: !this.busy, onActivate: () => this.onAction('skills') })
          if (this.canRunDemo) {
            SheetMenuButton({ glyph: $r('app.media.ha_file'), label: '体验离线表格示例',
              available: !this.busy, onActivate: () => this.onAction('demo') })
          }
        }.width('100%').padding({ top: 12, right: 19, bottom: 18, left: 19 })
      }.width('100%').constraintSize({ maxWidth: 480, maxHeight: '88%' }).align(Alignment.Top)
        .backgroundColor(PANEL).borderRadius(22)
    }.width('100%').height('100%')
  }
}

@ComponentV2
export struct ProfileChangeSheet {
  @Param target?: ModelProfile = undefined
  @Param canContinue: boolean = false
  @Param mobile: boolean = true
  @Param busy: boolean = false
  @Event onFinish: (continueChat: boolean) => void = () => {}
  @Event onCancel: () => void = () => {}

  build() {
    Stack({ alignContent: this.mobile ? Alignment.Bottom : Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor($r('app.color.theme_scrim'))
        .onClick(() => this.onCancel())
      Scroll() {
        Column({ space: 14 }) {
          Row({ space: 8 }) {
            Text('切换模型配置').fontSize(20).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
            SheetIconButton({ label: '取消切换', available: !this.busy, onActivate: () => this.onCancel() })
          }.width('100%')
          Column({ space: 5 }) {
            Text(this.target?.name ?? '').fontSize(16).fontWeight(FontWeight.Medium).fontColor(INK).width('100%')
            Text('服务   ' + (this.target?.address ?? '')).fontColor(MUTED).fontSize(13)
              .lineHeight(19).wordBreak(WordBreak.BREAK_ALL).width('100%')
            Text('模型   ' + (this.target?.model ?? '')).fontColor(MUTED).fontSize(13)
              .wordBreak(WordBreak.BREAK_ALL).width('100%')
          }.width('100%').backgroundColor(SURFACE).borderRadius(13).padding(12)
          if (this.canContinue) {
            Text('带上下文继续后，下一次发送会把最近最多 21 条对话消息发给上面的服务。')
              .fontColor(INK).fontSize(14).lineHeight(21).width('100%')
            Text(this.target?.chatOnly
              ? '此配置采用纯对话，文件工具会停用。原文件仍保存在本机。'
              : '此配置的工具可读取此会话原有的材料与生成文件，并将读取内容发送给该服务。')
              .fontColor(INK).fontSize(14).lineHeight(21).width('100%')
            Text('开新对话会保留文字草稿，原会话和文件仍留在本机。')
              .fontColor(MUTED).fontSize(13).lineHeight(19).width('100%')
            SheetMenuButton({ glyph: $r('app.media.ha_check'), label: '带上下文继续',
              available: !this.busy, main: true, onActivate: () => this.onFinish(true) })
          } else {
            Text('当前会话仅供查看。可用所选配置另开对话，已有记录和文字草稿会保留。')
              .fontColor(INK).fontSize(14).lineHeight(21).width('100%')
          }
          SheetMenuButton({ glyph: $r('app.media.ha_new'), label: '开新对话',
            available: !this.busy, main: !this.canContinue, onActivate: () => this.onFinish(false) })
          SheetMenuButton({ glyph: $r('app.media.ha_close'), label: '取消',
            available: !this.busy, onActivate: () => this.onCancel() })
        }.width('100%').padding({ top: 14, right: 19, bottom: 18, left: 19 })
      }.width('100%').constraintSize({ maxWidth: 480, maxHeight: '91%' }).align(Alignment.Top)
        .backgroundColor(PANEL).borderRadius(22)
    }.width('100%').height('100%')
  }
}

@ComponentV2
export struct TaskManageSheet {
  @Param mobile: boolean = true
  @Param usesSandbox: boolean = true
  @Param action: string = ''
  @Param title: string = ''
  @Param taskName: string = ''
  @Param tip: string = ''
  @Param deleted: boolean = false
  @Param pinned: boolean = false
  @Param busy: boolean = false
  @Event onChangeAction: (action: string) => void = () => {}
  @Event onChangeName: (name: string) => void = () => {}
  @Event onPin: () => void = () => {}
  @Event onRename: () => void = () => {}
  @Event onDelete: () => void = () => {}
  @Event onClose: () => void = () => {}

  build() {
    Stack({ alignContent: this.mobile ? Alignment.Bottom : Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor($r('app.color.theme_scrim')).onClick(() => this.onClose())
      Column({ space: 12 }) {
        Text(this.action === 'rename' ? '重命名会话' : this.action === 'delete' ? '删除会话？' : '会话管理')
          .fontSize(19).fontWeight(FontWeight.Bold).fontColor(INK).width('100%')
        Text(this.title).fontSize(14).fontColor(MUTED).width('100%')
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.action === 'menu') {
          Button(this.pinned ? '取消置顶' : '置顶会话', { type: ButtonType.Normal }).width('100%').height(44).borderRadius(10)
            .fontColor(ACCENT).backgroundColor(SURFACE).enabled(!this.busy).onClick(() => this.onPin())
          Button('重命名', { type: ButtonType.Normal }).width('100%').height(44).borderRadius(10)
            .fontColor(ACCENT).backgroundColor(SURFACE).onClick(() => this.onChangeAction('rename'))
          Button('删除会话', { type: ButtonType.Normal }).width('100%').height(44).borderRadius(10)
            .fontColor($r('app.color.theme_danger')).backgroundColor(SURFACE).onClick(() => this.onChangeAction('delete'))
        } else if (this.action === 'rename') {
          TextInput({ text: this.taskName, placeholder: '请输入会话名称' }).width('100%').height(48).placeholderColor(PLACEHOLDER)
            .backgroundColor(SURFACE).fontColor(INK).borderRadius(10).enabled(!this.busy)
            .onChange((value: string) => this.onChangeName(value))
        } else if (!this.deleted) {
          Text(this.usesSandbox ? '此操作将删除会话、草稿，以及会话内的附件副本和生成文件。原件与已另存的文件会保留。' :
            '此操作将删除本地会话和执行记录。工作区目录中的文件会保留。')
            .fontSize(14).fontColor(INK).lineHeight(21).width('100%')
        }
        if (this.tip) {
          Text(this.tip).fontSize(13).fontColor($r('app.color.theme_danger')).width('100%')
        }
        Row({ space: 8 }) {
          Blank()
          Button(this.deleted ? '关闭' : '取消', { type: ButtonType.Normal }).height(42).borderRadius(10)
            .fontColor(ACCENT).backgroundColor(SURFACE).enabled(!this.busy).onClick(() => this.onClose())
          if (this.action === 'rename') {
            Button('保存', { type: ButtonType.Normal }).height(42).borderRadius(10)
              .fontColor(ON_PRIMARY).backgroundColor(PRIMARY).enabled(!this.busy && !!this.taskName.trim())
              .onClick(() => this.onRename())
          } else if (this.action === 'delete') {
            Button(this.deleted ? '重试清理' : '确认删除', { type: ButtonType.Normal }).height(42).borderRadius(10)
              .fontColor(ON_DANGER).backgroundColor(DANGER_PRIMARY).enabled(!this.busy).onClick(() => this.onDelete())
          }
        }.width('100%')
      }.width(this.mobile ? '100%' : 380).padding(18).backgroundColor(CANVAS).borderRadius(18)
    }.width('100%').height('100%')
  }
}
