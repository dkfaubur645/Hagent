import { MarkdownBlock, MarkdownSpan, TableLayout, fitTableColumns, parseMarkdown } from '../platform/Markdown';

const MD_INK = $r('app.color.theme_markdown_ink');
const MD_GREEN = $r('app.color.theme_accent');
const MD_MUTED = $r('app.color.theme_markdown_muted');
const MD_LINE = $r('app.color.theme_markdown_line');

@ComponentV2
struct MarkdownTable {
  @Param rows: string[][] = [];
  @Param columns: number[] = [];
  @Local viewport: number = 325;

  @Computed
  get layout(): TableLayout {
    return fitTableColumns(this.columns, this.viewport);
  }

  build() {
    Scroll() {
      Column({ space: 0 }) {
        ForEach(this.rows, (row: string[], rowIndex: number) => {
          Row({ space: 0 }) {
            ForEach(row, (value: string, cellIndex: number) => {
              Text(value || ' ').width(this.layout.widths[cellIndex]).fontSize(14).lineHeight(22).fontColor(MD_INK)
                .fontWeight(rowIndex === 0 ? FontWeight.Bold : FontWeight.Normal)
                .padding({ left: 10, right: 10, top: 9, bottom: 9 })
                .wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
            }, (_value: string, cellIndex: number) => cellIndex.toString())
          }.alignItems(VerticalAlign.Top).backgroundColor(rowIndex === 0 ? $r('app.color.theme_markdown_header') : $r('app.color.theme_canvas'))
          Divider().color(MD_LINE)
        }, (_row: string[], rowIndex: number) => rowIndex.toString())
      }.width(this.layout.total)
    }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto).align(Alignment.Start)
      .borderRadius(10).border({ width: 1, color: MD_LINE }).clip(true)
      .onAreaChange((_old: Area, area: Area) => {
        const actual = Math.floor(Number(area.width));
        if (Number.isFinite(actual) && actual > 0 && actual !== this.viewport) this.viewport = actual;
      })
  }
}

@ComponentV2
export struct MarkdownMessage {
  @Param content: string = '';
  @Param streaming: boolean = false;
  @Event onCopy: (value: string) => void = () => {};
  @Local viewport: number = 325;

  @Builder
  rich(block: MarkdownBlock, size: number, heading: boolean) {
    Text() {
      ForEach(block.spans, (item: MarkdownSpan) => {
        if (item.link) {
          Span(item.text).fontColor(MD_GREEN).fontSize(size)
            .fontWeight(item.bold || heading ? FontWeight.Bold : FontWeight.Normal)
            .fontStyle(item.italic ? FontStyle.Italic : FontStyle.Normal)
            .decoration({ type: TextDecorationType.Underline, color: MD_GREEN })
            .onClick(() => this.onCopy(item.link))
        } else if (item.code) {
          Span(item.text).fontColor(MD_GREEN).fontSize(size - 1).fontFamily('monospace')
            .fontWeight(item.bold || heading ? FontWeight.Bold : FontWeight.Normal)
            .fontStyle(item.italic ? FontStyle.Italic : FontStyle.Normal)
            .textBackgroundStyle({ color: $r('app.color.theme_markdown_inline'), radius: 4 })
        } else {
          Span(item.text).fontSize(size).fontColor(MD_INK)
            .fontWeight(item.bold || heading ? FontWeight.Bold : FontWeight.Normal)
            .fontStyle(item.italic ? FontStyle.Italic : FontStyle.Normal)
        }
      }, (_item: MarkdownSpan, index: number) => index.toString())
    }.width('100%').fontSize(size).lineHeight(heading ? size + 9 : 26)
      .fontColor(MD_INK).textAlign(TextAlign.Start).wordBreak(WordBreak.BREAK_WORD)
      .copyOption(CopyOptions.LocalDevice).textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
  }

  @Builder
  codeBlock(block: MarkdownBlock) {
    Column({ space: 0 }) {
      Row({ space: 6 }) {
        Text(block.label || '代码').fontSize(13).fontWeight(FontWeight.Medium).fontColor(MD_MUTED)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (block.partial) { Text('生成中').fontSize(11).fontColor(MD_MUTED) }
        Button('复制代码', { type: ButtonType.Normal })
          .fontSize(12).fontColor(MD_GREEN).backgroundColor(Color.Transparent).height(34)
          .borderRadius(6).padding({ left: 10, right: 10 }).onClick(() => this.onCopy(block.text))
      }.width('100%').padding({ left: 12, right: 6 }).backgroundColor($r('app.color.theme_markdown_header'))
      Divider().color(MD_LINE)
      Scroll() {
        Text(block.text || ' ').fontSize(13).lineHeight(21).fontFamily('monospace').fontColor(MD_INK)
          .width(Math.max(block.codeWidth, this.viewport - 2)).padding({ left: 12, right: 12, top: 12, bottom: 12 })
          .wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
          .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
      }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto).align(Alignment.Start)
    }.width('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.theme_markdown_code'))
      .borderRadius(12).border({ width: 1, color: MD_LINE }).clip(true)
  }

  @Builder
  renderBlock(block: MarkdownBlock) {
    if (block.kind === 'heading') {
      this.rich(block, block.level === 1 ? 24 : block.level === 2 ? 21 : 18, true)
    } else if (block.kind === 'code') {
      this.codeBlock(block)
    } else if (block.kind === 'table') {
      MarkdownTable({ rows: block.rows, columns: block.tableColumns })
    } else if (block.kind === 'rule') {
      Divider().color(MD_LINE).width('100%').margin({ top: 4, bottom: 4 })
    } else if (block.kind === 'quote') {
      Column() { this.rich(block, 16, false) }
        .width('100%').padding({ left: 12, right: 10, top: 8, bottom: 8 })
        .border({ width: { left: 3 }, color: $r('app.color.theme_markdown_quote_line') }).backgroundColor($r('app.color.theme_markdown_quote'))
        .borderRadius(4)
    } else if (block.kind === 'list') {
      Row({ space: 8 }) {
        Text(block.label).fontSize(16).lineHeight(26).fontColor(MD_GREEN).fontWeight(FontWeight.Medium)
        Column() { this.rich(block, 16, false) }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').padding({ left: block.level * 12 }).alignItems(VerticalAlign.Top)
    } else if (block.kind === 'plain') {
      Text(block.text).fontSize(16).lineHeight(26).fontColor(MD_INK).width('100%')
        .wordBreak(WordBreak.BREAK_WORD).copyOption(CopyOptions.LocalDevice)
        .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
    } else {
      this.rich(block, 16, false)
    }
  }

  build() {
    Column({ space: 9 }) {
      ForEach(parseMarkdown(this.content, this.streaming), (block: MarkdownBlock) => {
        this.renderBlock(block)
      }, (block: MarkdownBlock) => block.key)
    }.width('100%').alignItems(HorizontalAlign.Start).onAreaChange((_old: Area, area: Area) => {
      const actual = Math.floor(Number(area.width));
      if (Number.isFinite(actual) && actual > 0 && actual !== this.viewport) this.viewport = actual;
    })
  }
}
