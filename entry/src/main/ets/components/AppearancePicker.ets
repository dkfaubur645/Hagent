import { AppearanceMode } from '../platform/Appearance'

@ComponentV2
export struct AppearancePicker {
  @Param mode: AppearanceMode = 'system'
  @Event onPick: (mode: AppearanceMode) => void = () => {}

  @Builder
  option(label: string, mode: AppearanceMode) {
    Button(label, { type: ButtonType.Normal })
      .height(44)
      .layoutWeight(1)
      .padding({ left: 5, right: 5 })
      .fontSize(14)
      .fontWeight(this.mode === mode ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.mode === mode ? $r('app.color.theme_on_primary') : $r('app.color.theme_ink'))
      .backgroundColor(this.mode === mode ? $r('app.color.theme_primary') : Color.Transparent)
      .borderRadius(10)
      .accessibilitySelected(this.mode === mode)
      .onClick(() => { if (this.mode !== mode) this.onPick(mode) })
  }

  build() {
    Column({ space: 8 }) {
      Text('外观').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.theme_ink')).width('100%')
      Row({ space: 4 }) {
        this.option('跟随系统', 'system')
        this.option('浅色', 'light')
        this.option('深色', 'dark')
      }.width('100%').padding(4).borderRadius(14).backgroundColor($r('app.color.theme_surface'))
    }.width('100%')
  }
}
