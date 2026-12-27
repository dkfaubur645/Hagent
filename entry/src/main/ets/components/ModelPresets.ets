import { PROVIDERS, ProviderPreset, PresetPick, providerIndex, modelIndex, pickProvider, pickModel } from '../network/Presets'

@ComponentV2
export struct ModelPresets {
  @Param address: string = ''
  @Param model: string = ''
  @Param disabled: boolean = false
  @Event onPick: (address: string, model: string) => void = () => {}
  @Local manualProvider: boolean = false
  @Local manualModel: boolean = false

  private provider(): number {
    return this.manualProvider ? PROVIDERS.length - 1 : providerIndex(this.address)
  }

  private providers(): SelectOption[] {
    return PROVIDERS.map((preset: ProviderPreset): SelectOption => ({ value: preset.name }))
  }

  private models(): SelectOption[] {
    const items: SelectOption[] = PROVIDERS[this.provider()].models.map((model: string): SelectOption => ({ value: model }))
    items.push({ value: '自定义模型' })
    return items
  }

  private selectedModel(): number {
    const models = PROVIDERS[this.provider()].models
    return this.manualModel ? models.length : modelIndex(this.provider(), this.model)
  }

  private selectProvider(index: number): void {
    this.manualProvider = index === PROVIDERS.length - 1
    this.manualModel = false
    const pick: PresetPick = pickProvider(index, this.address, this.model)
    if (pick.address !== this.address || pick.model !== this.model) this.onPick(pick.address, pick.model)
  }

  private selectModel(index: number): void {
    this.manualModel = index === PROVIDERS[this.provider()].models.length
    const pick: PresetPick = pickModel(this.provider(), index, this.address, this.model)
    if (pick.model !== this.model) this.onPick(pick.address, pick.model)
  }

  build() {
    Column({ space: 8 }) {
      Text('服务商').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.theme_muted')).width('100%')
      Select(this.providers())
        .selected(this.provider())
        .value(PROVIDERS[this.provider()].name)
        .width('100%')
        .height(46)
        .backgroundColor($r('app.color.theme_surface'))
        .fontColor($r('app.color.theme_ink'))
        .menuBackgroundColor($r('app.color.theme_panel'))
        .optionFontColor($r('app.color.theme_ink'))
        .selectedOptionBgColor($r('app.color.theme_selected'))
        .selectedOptionFontColor($r('app.color.theme_accent'))
        .enabled(!this.disabled)
        .onSelect((index: number) => { this.selectProvider(index) })
      if (PROVIDERS[this.provider()].models.length > 0) {
        Text('常用模型').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.theme_muted')).width('100%')
        Select(this.models())
          .selected(this.selectedModel())
          .value(this.models()[this.selectedModel()].value)
          .width('100%')
          .height(46)
          .backgroundColor($r('app.color.theme_surface'))
          .fontColor($r('app.color.theme_ink'))
          .menuBackgroundColor($r('app.color.theme_panel'))
          .optionFontColor($r('app.color.theme_ink'))
          .selectedOptionBgColor($r('app.color.theme_selected'))
          .selectedOptionFontColor($r('app.color.theme_accent'))
          .enabled(!this.disabled)
          .onSelect((index: number) => { this.selectModel(index) })
      }
      if (PROVIDERS[this.provider()].name === '本地 Ollama') {
        Text('远程电脑上的 Ollama 请改填电脑的局域网 IPv4 地址，密钥留空。')
          .fontSize(12).fontColor($r('app.color.theme_muted')).width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
