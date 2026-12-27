@Entry
@Component
struct WidgetCard {
  @LocalStorageProp('remaining') remaining: number = 0;
  @LocalStorageProp('line1') line1: string = '';
  @LocalStorageProp('line2') line2: string = '';
  @LocalStorageProp('line3') line3: string = '';

  private openShortcut(shortcut: string): void {
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: {
        'hagent.shortcut': shortcut
      }
    });
  }

  build() {
    Column({ space: 6 }) {
      Row() {
        Text(`Hagent · 待办 (${this.remaining})`)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor('#111827')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Blank()
      }
      .width('100%')
      .onClick(() => {
        this.openShortcut('todos');
      })

      Column({ space: 3 }) {
        if (this.line1.length > 0) {
          Text(`• ${this.line1}`)
            .fontSize(11)
            .fontColor('#374151')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          if (this.line2.length > 0) {
            Text(`• ${this.line2}`)
              .fontSize(11)
              .fontColor('#374151')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          if (this.line3.length > 0) {
            Text(`• ${this.line3}`)
              .fontSize(11)
              .fontColor('#374151')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
        } else {
          Text('今日暂无待办，点按快速开始')
            .fontSize(11)
            .fontColor('#6B7280')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Start)
      .alignItems(HorizontalAlign.Start)
      .onClick(() => {
        this.openShortcut('todos');
      })

      Row({ space: 6 }) {
        Button('语音')
          .fontSize(11)
          .height(26)
          .layoutWeight(1)
          .backgroundColor('#EEF2FF')
          .fontColor('#3730A3')
          .onClick(() => {
            this.openShortcut('voice');
          })
        Button('提字')
          .fontSize(11)
          .height(26)
          .layoutWeight(1)
          .backgroundColor('#ECFEFF')
          .fontColor('#155E75')
          .onClick(() => {
            this.openShortcut('ocr');
          })
        Button('新建')
          .fontSize(11)
          .height(26)
          .layoutWeight(1)
          .backgroundColor('#111827')
          .fontColor('#FFFFFF')
          .onClick(() => {
            this.openShortcut('new');
          })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(12)
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
  }
}
