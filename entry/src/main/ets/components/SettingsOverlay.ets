import { AppearanceMode } from '../platform/Appearance'
import { AppearancePicker } from './AppearancePicker'
import { ModelPresets } from './ModelPresets'

const INK = $r('app.color.theme_ink')
const MUTED = $r('app.color.theme_muted')
const ACCENT = $r('app.color.theme_accent')
const PRIMARY = $r('app.color.theme_primary')
const ON_PRIMARY = $r('app.color.theme_on_primary')
const SURFACE = $r('app.color.theme_surface')
const CANVAS = $r('app.color.theme_canvas')
const LINE = $r('app.color.theme_line')
const PLACEHOLDER = $r('app.color.theme_placeholder')

@ComponentV2
struct SettingsActionButton {
  @Param label: string = ''
  @Param main: boolean = false
  @Param mobile: boolean = false
  @Event onActivate: () => void = () => {}

  build() {
    Button(this.label, { type: ButtonType.Normal })
      .fontSize(14).fontWeight(FontWeight.Medium)
      .height(this.mobile ? 44 : 38).borderRadius(10)
      .padding({ left: 15, right: 15 })
      .backgroundColor(this.main ? PRIMARY : $r('app.color.theme_surface_hover'))
      .fontColor(this.main ? ON_PRIMARY : ACCENT)
      .onClick(() => this.onActivate())
  }
}

@ComponentV2
export struct SettingsOverlay {
  @Param mobile: boolean = true
  @Param usesSandbox: boolean = true
  @Param busy: boolean = false
  @Param testing: boolean = false
  @Param editProfileId: string = ''
  @Param originalName: string = ''
  @Param originalUrl: string = ''
  @Param editName: string = ''
  @Param editUrl: string = ''
  @Param editModel: string = ''
  @Param editKey: string = ''
  @Param editSearch: string = ''
  @Param editChatOnly: boolean = false
  @Param credentialSaved: boolean = false
  @Param settingsTip: string = ''
  @Param discardSettings: boolean = false
  @Param confirmProfileDelete: boolean = false
  @Param confirmClear: boolean = false
  @Param modelChoices: string[] = []
  @Param filteredChoices: string[] = []
  @Param modelFilter: string = ''
  @Param appearance: AppearanceMode = 'system'
  @Param appearanceTip: string = ''

  @Event onBack: () => void = () => {}
  @Event onCancelDiscard: () => void = () => {}
  @Event onConfirmDiscard: () => void = () => {}
  @Event onSelectAppearance: (mode: AppearanceMode) => void = () => {}
  @Event onChangeName: (value: string) => void = () => {}
  @Event onEditAddress: (address: string, model: string) => void = () => {}
  @Event onChangeKey: (value: string) => void = () => {}
  @Event onClearKey: () => void = () => {}
  @Event onFetchModels: () => void = () => {}
  @Event onChangeModel: (value: string) => void = () => {}
  @Event onChangeModelFilter: (value: string) => void = () => {}
  @Event onPickModelChoice: (id: string) => void = () => {}
  @Event onCloseModelChoices: () => void = () => {}
  @Event onChangeChatOnly: (on: boolean) => void = () => {}
  @Event onChangeSearch: (value: string) => void = () => {}
  @Event onRequestDeleteProfile: (confirm: boolean) => void = () => {}
  @Event onDeleteProfile: () => void = () => {}
  @Event onRequestClearTasks: (confirm: boolean) => void = () => {}
  @Event onClearTasks: () => void = () => {}
  @Event onSaveConfig: (testOnly: boolean) => void = () => {}

  private settingsScroll: Scroller = new Scroller()

  private openBottomConfirm(deleteProfile: boolean): void {
    if (deleteProfile) this.onRequestDeleteProfile(true)
    else this.onRequestClearTasks(true)
    setTimeout(() => {
      this.settingsScroll.scrollEdge(Edge.Bottom)
    }, 70)
  }

  @Builder
  modelChoiceList() {
    Column({ space: 6 }) {
      Row() {
        Text('服务提供的模型').fontSize(14).fontColor(INK).fontWeight(FontWeight.Medium).layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ha_close')).width(22).height(22).fillColor(INK)
            .objectFit(ImageFit.Contain).accessibilityLevel('no')
        }.width(40).height(40).padding(0).backgroundColor(Color.Transparent)
          .enabled(!this.busy).accessibilityText('关闭模型列表')
          .onClick(() => this.onCloseModelChoices())
      }.width('100%')
      if (this.modelChoices.length > 8) {
        TextInput({ text: this.modelFilter, placeholder: '筛选模型 ID' }).fontColor(INK).placeholderColor(PLACEHOLDER)
          .height(44).backgroundColor(CANVAS).borderRadius(10).enabled(!this.busy)
          .onChange((value: string) => this.onChangeModelFilter(value))
      }
      if (this.filteredChoices.length) {
        List({ space: 2 }) {
          ForEach(this.filteredChoices, (id: string) => {
            ListItem() {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 5 }) {
                  Text(id).layoutWeight(1).fontSize(13).fontColor(INK).maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (id === this.editModel) {
                    Image($r('app.media.ha_check')).width(18).height(18).fillColor(ACCENT).accessibilityLevel('no')
                  }
                }.width('100%')
              }.width('100%').constraintSize({ minHeight: 44 }).backgroundColor(Color.Transparent)
                .padding({ left: 6, right: 6 }).enabled(!this.busy)
                .accessibilitySelected(id === this.editModel)
                .onClick(() => this.onPickModelChoice(id))
            }
          }, (id: string) => id)
        }.width('100%').constraintSize({ maxHeight: 180 }).nestedScroll({
          scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST
        })
      } else {
        Text('没有匹配的模型 ID').fontSize(13).fontColor(MUTED).width('100%')
      }
      if (this.modelChoices.length > 60 && !this.modelFilter.trim()) {
        Text('可筛选完整列表。').fontSize(12).fontColor(MUTED).width('100%')
      }
    }.width('100%').padding(9).backgroundColor(SURFACE).borderRadius(12)
  }

  build() {
    Column() {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text(this.editProfileId ? '编辑模型配置' : '新增模型配置')
            .fontSize(this.mobile ? 19 : 23).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
          if (!this.busy) {
            SettingsActionButton({ label: '返回', main: false, mobile: this.mobile, onActivate: () => this.onBack() })
          } else if (this.testing) {
            SettingsActionButton({ label: '取消请求', main: false, mobile: this.mobile, onActivate: () => this.onBack() })
          }
        }.width('100%')
        if (this.settingsTip) {
          Text(this.settingsTip).fontColor($r('app.color.theme_warning')).fontSize(13).lineHeight(19).width('100%')
        }
        if (this.discardSettings) {
          Column({ space: 5 }) {
            Text('放弃尚未保存的设置？').fontColor($r('app.color.theme_danger')).fontSize(14).width('100%')
            Row({ space: 8 }) {
              SettingsActionButton({ label: '继续编辑', main: false, mobile: this.mobile,
                onActivate: () => this.onCancelDiscard() })
              SettingsActionButton({ label: '放弃更改', main: true, mobile: this.mobile,
                onActivate: () => this.onConfirmDiscard() })
            }.width('100%')
          }.width('100%')
        }
        Divider().color(LINE)
        Scroll(this.settingsScroll) {
          Column({ space: 12 }) {
            AppearancePicker({ mode: this.appearance, onPick: (mode: AppearanceMode) => this.onSelectAppearance(mode) })
            if (this.appearanceTip) {
              Text(this.appearanceTip).fontColor($r('app.color.theme_warning')).fontSize(13).width('100%')
            }
            Divider().color(LINE)
            Text('配置名称').fontSize(14).fontColor(INK)
            TextInput({ text: this.editName, placeholder: '留空时使用模型 ID' }).fontColor(INK)
              .backgroundColor(SURFACE).placeholderColor(PLACEHOLDER).borderRadius(10).enabled(!this.busy)
              .onChange((value: string) => this.onChangeName(value))
            ModelPresets({ address: this.editUrl, model: this.editModel, disabled: this.busy,
              onPick: (address: string, model: string) => this.onEditAddress(address, model) })
            Text('服务地址').fontSize(14).fontColor(INK)
            TextInput({ text: this.editUrl, placeholder: 'https://api.openai.com/v1' }).fontColor(INK)
              .backgroundColor(SURFACE).placeholderColor(PLACEHOLDER).borderRadius(10).enabled(!this.busy)
              .onChange((s: string) => this.onEditAddress(s, this.editModel))
            Text('填写接口前缀，应用会追加 /chat/completions。局域网 HTTP 仅支持带端口的私网 IPv4 或 127.0.0.1，须以 /v1 结尾，且不允许密钥。')
              .fontSize(13).fontColor(MUTED).lineHeight(20)
            if (this.editUrl.trim().startsWith('http:')) {
              Text('当前使用明文连接。网络中的其他人可能看到对话和文件内容。').fontSize(13).fontColor($r('app.color.theme_danger'))
            }
            Row() {
              Text('API 密钥').fontSize(14).fontColor(INK)
              Blank()
              if (this.credentialSaved && this.editUrl.trim().replace(/\/+$/, '') === this.originalUrl && !this.busy) {
                Text('移除已保存密钥').fontColor($r('app.color.theme_danger')).fontSize(13).onClick(() => this.onClearKey())
              }
            }.width('100%')
            TextInput({ text: this.editKey, placeholder: this.credentialSaved && this.editUrl.trim().replace(/\/+$/, '') === this.originalUrl ?
              '已保存在系统密钥库，留空沿用' : '无鉴权服务可留空' }).type(InputType.Password).placeholderColor(PLACEHOLDER)
              .fontColor(INK).backgroundColor(SURFACE).borderRadius(10).enabled(!this.busy)
              .onChange((s: string) => this.onChangeKey(s))
            Text('每项配置有独立密钥。更换服务地址后需要重新填写密钥。').fontColor(MUTED).fontSize(13)
            Row({ space: 8 }) {
              Text('模型 ID').fontSize(14).fontColor(INK).layoutWeight(1)
              Button({ type: ButtonType.Normal }) {
                Row({ space: 5 }) {
                  Image($r('app.media.ha_link')).width(17).height(17).fillColor(ACCENT).accessibilityLevel('no')
                  Text('获取模型').fontColor(ACCENT).fontSize(13)
                }
              }.height(44).padding({ left: 10, right: 10 }).backgroundColor(SURFACE).borderRadius(11)
                .enabled(!this.busy && !this.confirmClear && !this.confirmProfileDelete && !!this.editUrl.trim())
                .onClick(() => this.onFetchModels())
            }.width('100%')
            TextInput({ text: this.editModel, placeholder: '选择或手动输入模型 ID' }).fontColor(INK).placeholderColor(PLACEHOLDER)
              .backgroundColor(SURFACE).borderRadius(10).enabled(!this.busy)
              .onChange((s: string) => this.onChangeModel(s))
            if (this.modelChoices.length > 0) {
              this.modelChoiceList()
            }

            Row({ space: 12 }) {
              Text('纯对话模式').fontColor(INK).fontSize(15)
                .fontWeight(FontWeight.Medium).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.editChatOnly }).selectedColor(ACCENT)
                .accessibilityText('纯对话模式').enabled(!this.busy)
                .onChange((on: boolean) => this.onChangeChatOnly(on))
            }.width('100%')
            Text(this.editChatOnly ? '已开启。向所选服务发送对话，关闭模型工具。' :
              '已关闭。模型可读取已发送的会话材料，写文件、联网搜索、更新待办和打开日历前会征求确认。')
              .fontSize(13).lineHeight(19).fontColor(MUTED)
            Text('搜索服务  ·  可选').fontColor(INK).fontSize(14)
            TextInput({ text: this.editSearch, placeholder: 'https://example.org/search?q={q}' }).fontColor(INK).placeholderColor(PLACEHOLDER)
              .backgroundColor(SURFACE).borderRadius(10).enabled(!this.busy).onChange((s: string) => this.onChangeSearch(s))
            Text('搜索地址保存在本机，请勿填写凭据。')
              .fontSize(13).lineHeight(20).fontColor(MUTED)
            Divider().color(LINE)
            if (this.confirmProfileDelete) {
              Text('删除「' + this.originalName + '」及其保存的密钥？会话历史会保留。')
                .fontSize(13).fontColor($r('app.color.theme_danger'))
              Row({ space: 8 }) {
                SettingsActionButton({ label: '取消', main: false, mobile: this.mobile,
                  onActivate: () => this.onRequestDeleteProfile(false) })
                SettingsActionButton({ label: '确认删除配置', main: true, mobile: this.mobile,
                  onActivate: () => this.onDeleteProfile() })
              }.enabled(!this.busy)
            } else if (this.editProfileId) {
              Button('删除此模型配置', { type: ButtonType.Normal }).height(44).borderRadius(10)
                .fontColor($r('app.color.theme_danger')).backgroundColor(Color.Transparent).fontSize(13)
                .enabled(!this.busy).onClick(() => this.openBottomConfirm(true))
            }
            if (this.confirmClear) {
              Text(this.usesSandbox ? '将永久删除本地会话、执行记录和附件及产物副本，保留模型设置。' :
                '将永久删除所有本地会话和执行记录，保留工作区目录文件与模型设置。')
                .fontSize(13).fontColor($r('app.color.theme_danger'))
              Row({ space: 8 }) {
                SettingsActionButton({ label: '取消', main: false, mobile: this.mobile,
                  onActivate: () => this.onRequestClearTasks(false) })
                SettingsActionButton({ label: '确认清除', main: true, mobile: this.mobile,
                  onActivate: () => this.onClearTasks() })
              }.enabled(!this.busy)
            } else {
              Button('清除本地会话与执行记录', { type: ButtonType.Normal }).height(44).borderRadius(10)
                .fontColor($r('app.color.theme_danger')).backgroundColor(Color.Transparent).fontSize(13)
                .enabled(!this.busy).onClick(() => this.openBottomConfirm(false))
            }
          }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 4, bottom: 12 })
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
        Divider().color(LINE)
        Text(this.editChatOnly ? '连接测试仅发送一条短文本。服务商可能计费。' :
          '连接测试发送短提示并检查工具调用。服务商可能计费。')
          .fontSize(12).lineHeight(17).fontColor(MUTED).width('100%')
        Row({ space: 10 }) {
          Button('测试连接', { type: ButtonType.Normal }).layoutWeight(1).height(44).borderRadius(12)
            .backgroundColor($r('app.color.theme_surface_hover')).fontColor(ACCENT).fontSize(15)
            .enabled(!this.busy && !this.confirmClear && !this.confirmProfileDelete)
            .onClick(() => this.onSaveConfig(true))
          Button('保存并选用', { type: ButtonType.Normal }).layoutWeight(1).height(44).borderRadius(12)
            .backgroundColor(PRIMARY).fontColor(ON_PRIMARY).fontSize(15)
            .enabled(!this.busy && !this.confirmClear && !this.confirmProfileDelete)
            .onClick(() => this.onSaveConfig(false))
        }.width('100%')
      }.width('100%').constraintSize({ maxWidth: 560 }).height('100%')
        .backgroundColor(CANVAS).borderRadius(this.mobile ? 0 : 18)
        .padding({ left: this.mobile ? 16 : 24, right: this.mobile ? 16 : 24, top: 10, bottom: 12 })
    }.height('100%').width('100%').alignItems(HorizontalAlign.Center)
      .backgroundColor(this.mobile ? CANVAS : $r('app.color.theme_scrim')).padding(this.mobile ? 0 : 20)
  }
}
