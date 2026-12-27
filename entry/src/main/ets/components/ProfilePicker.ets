import { ModelProfile } from '../platform/Profiles'
import { PROVIDERS, providerIndex } from '../network/Presets'

function serviceLabel(address: string): string {
  const provider = providerIndex(address)
  if (provider < PROVIDERS.length - 1) return PROVIDERS[provider].name
  const authority = /^https?:\/\/([a-z0-9.-]+(?::[0-9]{1,5})?)(?:[/?#]|$)/i.exec(address.trim())
  return authority ? authority[1].toLowerCase() : '自定义服务'
}

@ComponentV2
export struct ProfilePicker {
  @Param profiles: ModelProfile[] = []
  @Param activeId: string = ''
  @Param mobile: boolean = false
  @Event onSelect: (id: string) => void = () => {}
  @Event onEdit: (id: string) => void = () => {}
  @Event onAdd: () => void = () => {}
  @Event onSettings: () => void = () => {}
  @Event onDismiss: () => void = () => {}

  private subtitle(profile: ModelProfile): string {
    const service = serviceLabel(profile.address)
    const subtitle = profile.model && profile.name !== profile.model ? profile.model + ' · ' + service : service
    const matching = this.profiles.filter((item: ModelProfile): boolean =>
      item.name === profile.name && item.model === profile.model && serviceLabel(item.address) === service)
    if (matching.length < 2) return subtitle
    const position = matching.findIndex((item: ModelProfile): boolean => item.id === profile.id)
    return subtitle + ' · 配置 ' + (position + 1).toString()
  }

  @Builder
  profileRow(profile: ModelProfile) {
    Row({ space: 6 }) {
      Button({ type: ButtonType.Normal }) {
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text(profile.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.theme_ink'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            if (profile.id === this.activeId) {
              Image($r('app.media.ha_check')).width(17).height(17)
                .fillColor($r('app.color.theme_accent')).accessibilityLevel('no')
            }
          }.width('100%')
          Text(this.subtitle(profile)).fontSize(13).fontColor($r('app.color.theme_muted'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).constraintSize({ minHeight: 56 }).padding({ left: 13, right: 13 }).borderRadius(14)
        .backgroundColor(profile.id === this.activeId ? $r('app.color.theme_selected') : $r('app.color.theme_surface'))
        .accessibilityText(profile.name + '，' + this.subtitle(profile))
        .accessibilitySelected(profile.id === this.activeId)
        .onClick(() => this.onSelect(profile.id))
      Button({ type: ButtonType.Normal }) {
        Image($r('app.media.ha_edit')).width(19).height(19)
          .fillColor($r('app.color.theme_accent')).accessibilityLevel('no')
      }.height(44).width(44).padding(0).borderRadius(12).backgroundColor(Color.Transparent)
        .accessibilityText('编辑 ' + profile.name)
        .onClick(() => this.onEdit(profile.id))
    }.width('100%')
  }

  build() {
    Stack({ alignContent: this.mobile ? Alignment.Bottom : Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor($r('app.color.theme_scrim'))
        .onClick(() => this.onDismiss())
      Scroll() {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text('模型配置').fontWeight(FontWeight.Bold).fontSize(22)
              .fontColor($r('app.color.theme_ink')).layoutWeight(1)
            Button({ type: ButtonType.Normal }) {
              Image($r('app.media.ha_close')).width(18).height(18)
                .fillColor($r('app.color.theme_ink')).accessibilityLevel('no')
            }.height(44).width(44).padding(0).borderRadius(22)
              .backgroundColor($r('app.color.theme_surface')).accessibilityText('关闭')
              .onClick(() => this.onDismiss())
          }.width('100%')
          if (this.profiles.length === 0) {
            Text('新增一个兼容 OpenAI 的模型配置即可开始。').fontSize(14).lineHeight(22)
              .fontColor($r('app.color.theme_muted')).width('100%').padding({ bottom: 4 })
          }
          ForEach(this.profiles, (profile: ModelProfile) => {
            this.profileRow(profile)
          }, (profile: ModelProfile) => profile.id)
          Divider().color($r('app.color.theme_line')).width('100%')
          Button({ type: ButtonType.Normal }) {
            Row({ space: 6 }) {
              Image($r('app.media.ha_plus')).width(17).height(17)
                .fillColor($r('app.color.theme_on_primary')).accessibilityLevel('no')
              Text('新增配置').fontSize(15).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.theme_on_primary'))
            }
          }.width('100%').height(46).borderRadius(14).backgroundColor($r('app.color.theme_primary'))
            .onClick(() => this.onAdd())
          Button('模型与外观设置', { type: ButtonType.Normal }).width('100%').height(44).borderRadius(14)
            .fontSize(15).fontColor($r('app.color.theme_accent')).backgroundColor($r('app.color.theme_surface'))
            .onClick(() => this.onSettings())
        }.width('100%').padding({ left: 20, right: 20, top: 14, bottom: 18 })
      }.width(this.mobile ? '100%' : 440).constraintSize({ maxHeight: '82%', maxWidth: '100%' })
        .scrollBar(BarState.Auto).backgroundColor($r('app.color.theme_panel')).borderRadius(24).clip(true)
    }.width('100%').height('100%')
  }
}
