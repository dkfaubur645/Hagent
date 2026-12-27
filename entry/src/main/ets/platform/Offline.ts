import type { Transport, CancelToken } from '../core/Agent'

// An explicit, deterministic preflight. No API key, file reads or network requests.
export class OfflineExample implements Transport {
  private started: boolean = false
  private mobile: boolean
  constructor(mobile: boolean = false) { this.mobile = mobile }
  async stream(body: string, emit: (chunk: string) => void, signal: CancelToken): Promise<void> {
    signal.check()
    if (!this.started) {
      this.started = true
      const args = JSON.stringify({
        path: '周计划示例.xlsx', sheetName: '本周计划',
        rows: [['事项', '负责人', '截止时间', '状态'], ['确认需求', '项目组', '周一', '待开始'],
          ['整理材料', '项目组', '周三', '待开始'], ['交付复盘', '项目组', '周五', '待开始']]
      })
      const call = { index: 0, id: 'sample', type: 'function', function: { name: 'create_xlsx', arguments: args } }
      emit('data: ' + JSON.stringify({ choices: [{ index: 0, delta: { tool_calls: [call] }, finish_reason: 'tool_calls' }] }) + '\n\n')
    } else {
      const content = body.includes('已保存 周计划示例.xlsx') ? (this.mobile ? '已在当前任务中生成「周计划示例.xlsx」。可从会话文件卡片预览或另存到系统文件。' : '已在工作区创建「周计划示例.xlsx」。可以用表格应用打开查看。') :
        (body.includes('用户已拒绝此工具操作') ? '已取消示例，没有写入文件。' : (this.mobile ? '示例未保存，请检查本地存储空间或是否已有同名文件。' : '示例未保存，请检查目录权限或是否已有同名文件。'))
      emit('data: ' + JSON.stringify({ choices: [{ index: 0, delta: { content: content }, finish_reason: 'stop' }] }) + '\n\n')
    }
    emit('data: [DONE]\n\n')
  }
}

