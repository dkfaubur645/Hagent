import { ApprovalDecision } from '../core/Agent'
import { CanvasDiffView, DiffLine } from '../platform/CanvasModel'
import { TableLayout, estimateTableColumns, fitTableColumns } from '../platform/Markdown'
import { toolLabel } from '../platform/Navigation'

const INK = $r('app.color.theme_ink')
const MUTED = $r('app.color.theme_muted')
const ACCENT = $r('app.color.theme_accent')
const PRIMARY = $r('app.color.theme_primary')
const ON_PRIMARY = $r('app.color.theme_on_primary')
const SURFACE = $r('app.color.theme_surface')
const LINE = $r('app.color.theme_line')
const PLACEHOLDER = $r('app.color.theme_placeholder')
const WARNING = $r('app.color.theme_warning')
const DANGER = $r('app.color.theme_danger')

@ComponentV2
export struct DiffBlockView {
  @Param diff: CanvasDiffView = { path: '', summary: '', added: 0, removed: 0, lines: [], truncated: false }
  @Param maxHeightVp: number = 160

  private linePrefix(line: DiffLine): string {
    if (line.kind === 'add') return '+ ' + (line.newLine > 0 ? line.newLine.toString().padStart(3, ' ') + ' ' : '    ')
    if (line.kind === 'remove') return '- ' + (line.oldLine > 0 ? line.oldLine.toString().padStart(3, ' ') + ' ' : '    ')
    if (line.kind === 'context') return '  ' + (line.newLine > 0 ? line.newLine.toString().padStart(3, ' ') + ' ' : '    ')
    return ''
  }

  private lineBackground(kind: string): ResourceColor {
    if (kind === 'add') return $r('app.color.theme_cyan_surface')
    if (kind === 'remove') return $r('app.color.theme_warning_note')
    if (kind === 'meta') return SURFACE
    return Color.Transparent
  }

  private lineColor(kind: string): Resource {
    if (kind === 'add') return $r('app.color.theme_cyan_ink')
    if (kind === 'remove') return DANGER
    if (kind === 'meta') return MUTED
    return INK
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        if (this.diff.path) {
          Text(this.diff.path).fontSize(12).fontWeight(FontWeight.Bold).fontColor(INK)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        } else {
          Blank()
        }
        Text(this.diff.summary).fontSize(11).fontColor(ACCENT).fontWeight(FontWeight.Medium)
      }.width('100%')
      Scroll() {
        Column({ space: 1 }) {
          ForEach(this.diff.lines, (line: DiffLine, index: number) => {
            Text(this.linePrefix(line) + line.text)
              .width('100%')
              .fontSize(12)
              .lineHeight(18)
              .fontFamily(line.kind === 'meta' ? 'sans-serif' : 'monospace')
              .fontColor(this.lineColor(line.kind))
              .backgroundColor(this.lineBackground(line.kind))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(4)
              .wordBreak(WordBreak.BREAK_ALL)
              .copyOption(CopyOptions.LocalDevice)
          }, (line: DiffLine, index: number) => index.toString() + ':' + line.kind + ':' + line.oldLine.toString() + ':' + line.newLine.toString())
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').constraintSize({ maxHeight: this.maxHeightVp }).align(Alignment.Top)
        .backgroundColor($r('app.color.theme_warning_inset')).padding(6).borderRadius(9)
        .border({ width: 1, color: LINE })
    }.width('100%')
  }
}

@ComponentV2
export struct DataGridPreview {
  @Param rows: string[][] = []
  @Param maxHeightVp: number = 220
  @Local viewport: number = 340

  @Computed
  get columns(): number[] {
    return estimateTableColumns(this.rows)
  }

  @Computed
  get layout(): TableLayout {
    return fitTableColumns(this.columns, this.viewport)
  }

  build() {
    Scroll() {
      Scroll() {
        Column({ space: 0 }) {
          ForEach(this.rows, (row: string[], rowIndex: number) => {
            Row({ space: 0 }) {
              ForEach(row, (cell: string, cellIndex: number) => {
                Text(cell || ' ')
                  .width(this.layout.widths[cellIndex] ?? 88)
                  .fontSize(13)
                  .lineHeight(20)
                  .fontColor(INK)
                  .fontWeight(rowIndex === 0 ? FontWeight.Bold : FontWeight.Normal)
                  .padding({ left: 9, right: 9, top: 7, bottom: 7 })
                  .wordBreak(WordBreak.BREAK_WORD)
                  .copyOption(CopyOptions.LocalDevice)
              }, (_cell: string, cellIndex: number) => cellIndex.toString())
            }.alignItems(VerticalAlign.Top)
              .backgroundColor(rowIndex === 0 ? $r('app.color.theme_markdown_header') : $r('app.color.theme_canvas'))
            Divider().color(LINE)
          }, (_row: string[], rowIndex: number) => rowIndex.toString())
        }.width(this.layout.total)
      }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto).align(Alignment.Start)
    }.width('100%').constraintSize({ maxHeight: this.maxHeightVp }).align(Alignment.Top)
      .borderRadius(10).border({ width: 1, color: LINE }).clip(true)
      .onAreaChange((_old: Area, area: Area) => {
        const actual = Math.floor(Number(area.width))
        if (Number.isFinite(actual) && actual > 0 && actual !== this.viewport) this.viewport = actual
      })
  }
}

@ComponentV2
export struct ApprovalCard {
  @Param pending: string = ''
  @Param detail: string = ''
  @Param preview: string = ''
  @Param diff?: CanvasDiffView = undefined
  @Param tableRows: string[][] = []
  @Param mobile: boolean = false
  @Param compactHeight: boolean = false
  @Event onDecide: (decision: ApprovalDecision) => void = () => {}
  @Event onStop: () => void = () => {}

  @Local showNoteInput: boolean = false
  @Local revisionNote: string = ''

  private submit(approved: boolean): void {
    const note = approved ? '' : this.revisionNote.trim()
    this.revisionNote = ''
    this.showNoteInput = false
    this.onDecide({ approved: approved, note: note })
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Image($r('app.media.ha_check')).width(21).height(21)
          .fillColor(WARNING).accessibilityLevel('no')
        Text(toolLabel(this.pending)).fontWeight(FontWeight.Bold).fontSize(15)
          .fontColor(WARNING).layoutWeight(1)
        Text('待你确认').fontSize(12).fontColor(WARNING)
      }.width('100%')
      Text(this.detail).fontSize(13).lineHeight(18).fontColor(WARNING).width('100%')

      if (this.diff && this.diff.lines.length > 0) {
        DiffBlockView({ diff: this.diff, maxHeightVp: this.compactHeight ? 90 : 155 })
      } else if (this.tableRows.length > 0) {
        DataGridPreview({ rows: this.tableRows, maxHeightVp: this.compactHeight ? 95 : 160 })
      } else {
        Scroll() {
          Text(this.preview).width('100%').fontSize(13).lineHeight(19).fontColor(INK)
            .wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
        }.constraintSize({ maxHeight: this.compactHeight ? 74 : 134 }).width('100%').align(Alignment.Top)
          .backgroundColor($r('app.color.theme_warning_inset')).padding(9).borderRadius(9)
      }

      if (this.showNoteInput) {
        TextInput({ text: this.revisionNote, placeholder: '说明希望模型如何调整参数（如：改成按部门分列 / 换个文件名）' })
          .width('100%').height(40).fontSize(13).fontColor(INK).placeholderColor(PLACEHOLDER)
          .backgroundColor($r('app.color.theme_panel')).borderRadius(10)
          .border({ width: 1, color: LINE })
          .onChange((value: string) => { this.revisionNote = value })
      }

      Row({ space: 6 }) {
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ha_stop')).width(22).height(22).fillColor(INK)
            .objectFit(ImageFit.Contain).accessibilityLevel('no')
        }.width(40).height(40).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText('停止任务').onClick(() => this.onStop())

        Button(this.showNoteInput ? '收起意见' : '附修改意见', { type: ButtonType.Normal })
          .fontSize(12).fontWeight(FontWeight.Medium).height(this.mobile ? 40 : 36).borderRadius(10)
          .padding({ left: 10, right: 10 }).backgroundColor(Color.Transparent).fontColor(ACCENT)
          .onClick(() => {
            this.showNoteInput = !this.showNoteInput
            if (!this.showNoteInput) this.revisionNote = ''
          })
        Blank()
        Button(this.revisionNote.trim().length > 0 ? '退回修改' : '拒绝', { type: ButtonType.Normal })
          .fontSize(14).fontWeight(FontWeight.Medium).height(this.mobile ? 42 : 38).borderRadius(10)
          .padding({ left: 13, right: 13 }).backgroundColor($r('app.color.theme_surface_hover')).fontColor(ACCENT)
          .onClick(() => this.submit(false))
        Button('仅允许本次', { type: ButtonType.Normal })
          .fontSize(14).fontWeight(FontWeight.Medium).height(this.mobile ? 42 : 38).borderRadius(10)
          .padding({ left: 14, right: 14 }).backgroundColor(PRIMARY).fontColor(ON_PRIMARY)
          .onClick(() => this.submit(true))
      }.width('100%')
    }.width('100%').padding(12).backgroundColor($r('app.color.theme_warning_surface')).borderRadius(16)
  }
}
