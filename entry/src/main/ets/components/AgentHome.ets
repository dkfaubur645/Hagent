const HOME_INK = $r('app.color.theme_ink')
const HOME_MUTED = $r('app.color.theme_muted')
const HOME_ACCENT = $r('app.color.theme_accent')
const HOME_LINE = $r('app.color.theme_line')

@ComponentV2
export struct AgentHome {
  @Param configured: boolean = false
  @Param chatOnly: boolean = false
  @Param hasDraft: boolean = false
  @Param remaining: number = 0
  @Param available: boolean = true
  @Event onAction: (key: string) => void = () => {}
  @Event onPrompt: (prompt: string) => void = () => {}

  private toolDetail(key: string, detail: string): string {
    return key === 'todos' && this.remaining > 0 ? this.remaining.toString() + ' 项待完成' : detail
  }

  @Builder
  tool(key: string, title: string, detail: string, icon: Resource, cyan: boolean) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 9 }) {
        Image(icon).width(20).height(20).objectFit(ImageFit.Contain)
          .fillColor(cyan ? $r('app.color.theme_cyan_ink') : HOME_ACCENT)
          .accessibilityLevel('no')
          .margin(6)
        Column({ space: 3 }) {
          Text(title).fontWeight(FontWeight.Medium).fontColor(HOME_INK).fontSize(14).width('100%')
          Text(this.toolDetail(key, detail)).fontColor(HOME_MUTED).fontSize(11).lineHeight(15).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
    }
    .layoutWeight(1).constraintSize({ minHeight: 66 })
    .padding({ left: 9, right: 6, top: 5, bottom: 5 })
    .backgroundColor(cyan ? $r('app.color.theme_cyan_surface') : $r('app.color.theme_surface'))
    .borderRadius(17).enabled(this.available)
    .accessibilityText(title + '，' + this.toolDetail(key, detail))
    .onClick(() => this.onAction(key))
  }

  @Builder
  prompt(label: string, draft: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 9 }) {
        Text(label).fontColor(HOME_INK).fontSize(14).layoutWeight(1)
        Image($r('app.media.ha_arrow_out')).width(15).height(15)
          .fillColor(HOME_ACCENT).accessibilityLevel('no')
      }.width('100%')
    }
    .width('100%').constraintSize({ minHeight: 44 }).padding({ left: 1, right: 2 })
    .backgroundColor(Color.Transparent)
    .enabled(this.available && !this.hasDraft)
    .onClick(() => {
      if (this.available && !this.hasDraft) this.onPrompt(draft)
    })
  }

  @Builder
  setup() {
    Row({ space: 10 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 7 }) {
          Image($r('app.media.ha_link')).width(17).height(17)
            .fillColor($r('app.color.theme_on_primary')).accessibilityLevel('no')
          Text('连接模型').fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.theme_on_primary'))
        }.justifyContent(FlexAlign.Center)
      }.layoutWeight(1).constraintSize({ minHeight: 46 }).padding({ left: 10, right: 10 })
        .borderRadius(15).backgroundColor($r('app.color.theme_primary')).enabled(this.available)
        .onClick(() => this.onAction('models'))
      if (!this.hasDraft) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 4 }) {
            Text('离线体验').fontColor(HOME_ACCENT).fontSize(14)
            Image($r('app.media.ha_chevron')).width(15).height(15).fillColor(HOME_ACCENT)
              .accessibilityLevel('no')
          }.justifyContent(FlexAlign.Center)
        }.layoutWeight(1).constraintSize({ minHeight: 46 }).padding({ left: 10, right: 10 })
          .border({ width: 1, color: HOME_LINE, radius: 15 })
          .backgroundColor($r('app.color.theme_panel')).enabled(this.available)
          .accessibilityText('离线体验，无需配置模型')
          .onClick(() => {
            if (this.available && !this.hasDraft) this.onAction('demo')
          })
      }
    }.width('100%')
  }

  build() {
    Column({ space: 18 }) {
      Row({ space: 4 }) {
        Column({ space: 7 }) {
          Text('今天想做什么？').fontSize(29).fontWeight(FontWeight.Bold)
            .fontColor(HOME_INK).letterSpacing(-0.6).width('100%')
          Text(this.configured
            ? (this.chatOnly ? '聊聊想法，或用手机工具处理手边材料。' : '从一段文字、一张图或一个想法开始。')
            : '自选模型，随手处理日常事务。')
            .fontSize(14).lineHeight(21).fontColor(HOME_MUTED).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Image($r('app.media.ha_brand')).width(84).height(84).objectFit(ImageFit.Contain)
          .accessibilityLevel('no')
      }.width('100%')
      if (!this.configured) {
        this.setup()
      }
      Column({ space: 7 }) {
        Row({ space: 6 }) {
          Text('手机工具').fontSize(15).fontWeight(FontWeight.Bold).fontColor(HOME_INK).layoutWeight(1)
          if (this.configured && !this.chatOnly) {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 3 }) {
                Text('全部技能').fontColor(HOME_ACCENT).fontSize(13)
                Image($r('app.media.ha_chevron')).width(13).height(13)
                  .fillColor(HOME_ACCENT).accessibilityLevel('no')
              }
            }.height(44).padding({ left: 8, right: 0 })
              .backgroundColor(Color.Transparent).enabled(this.available)
              .onClick(() => this.onAction('skills'))
          }
        }.width('100%')
        Row({ space: 8 }) {
          this.tool('ocr', '图片提字', '识别照片和截图', $r('app.media.ha_scan'), true)
          this.tool('todos', '我的待办', '查看本机清单', $r('app.media.ha_todo'), false)
        }.width('100%')
        Row({ space: 8 }) {
          this.tool('calendar', '系统日程', '打开日历编辑', $r('app.media.ha_calendar'), false)
          if (this.configured && !this.chatOnly) {
            this.tool('files', '添加附件', '选取手机文档', $r('app.media.ha_file'), true)
          } else {
            this.tool('skills', '全部技能', '查看可用能力', $r('app.media.ha_skills'), true)
          }
        }.width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start)
      if (this.configured && !this.hasDraft) {
        Column() {
          Text('试试这样问').fontSize(13).fontWeight(FontWeight.Medium).fontColor(HOME_MUTED)
            .width('100%').margin({ bottom: 3 })
          this.prompt('润色一段文字', '请润色下面的文字，保留原意，让表达更简洁自然：')
          Divider().width('100%').color(HOME_LINE)
          if (this.chatOnly) {
            this.prompt('梳理零散笔记', '请把下面的笔记整理成一份条理清楚的摘要：')
          } else {
            this.prompt('把会议记录变成待办', '请从下面的会议记录提取待办、负责人和截止时间，先让我核对，再写入待办清单：')
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      if (!this.configured) {
        Row({ space: 10 }) {
          Stack({ alignContent: Alignment.Center }) {
            Image($r('app.media.ha_check')).width(16).height(16)
              .fillColor(HOME_ACCENT).accessibilityLevel('no')
          }.width(30).height(30).borderRadius(11).backgroundColor($r('app.color.theme_icon_surface'))
          Column({ space: 3 }) {
            Text('密钥保存在本机').fontSize(13).fontWeight(FontWeight.Medium).fontColor(HOME_INK).width('100%')
            Text('内容由你主动发送，写入前需确认。').fontSize(12).lineHeight(17)
              .fontColor(HOME_MUTED).width('100%')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%').padding({ top: 10, bottom: 2 })
      }
    }.width('100%').constraintSize({ maxWidth: 490 })
      .padding({ left: 4, right: 4, top: 20, bottom: 10 }).alignItems(HorizontalAlign.Start)
  }
}

