export type FormFactor = 'phone' | 'tablet' | '2in1'

export interface DeviceCapabilities {
  formFactor: FormFactor
  isPhone: boolean
  isTablet: boolean
  isDesktop: boolean
  usesSessionSandbox: boolean
  supportsDirectoryWorkspace: boolean
  supportsAttachments: boolean
  supportsOcrCapture: boolean
  supportsLocalTodos: boolean
  supportsSystemCalendar: boolean
  supportsSystemShareIntake: boolean
  supportsSplitSidebar: boolean
  supportsSplitCanvas: boolean
  supportsKeyboardShortcuts: boolean
}

export interface SkillTemplate {
  id: string
  title: string
  summary: string
  prompt: string
  requiresTools: boolean
  requiresDirectory: boolean
  surfaces: FormFactor[]
}

export const SIDEBAR_BREAKPOINT_VP = 760
export const CANVAS_BREAKPOINT_VP = 1020

export function normalizeFormFactor(deviceType: string): FormFactor {
  const normalized = (deviceType || '').trim().toLowerCase()
  if (normalized === 'phone') return 'phone'
  if (normalized === 'tablet') return 'tablet'
  return '2in1'
}

export function resolveDeviceCapabilities(deviceType: string, widthVp: number,
  workspaceUri: string = ''): DeviceCapabilities {
  const formFactor = normalizeFormFactor(deviceType)
  const isPhone = formFactor === 'phone'
  const isTablet = formFactor === 'tablet'
  const isDesktop = formFactor === '2in1'
  const hasDirectoryWorkspace = workspaceUri.startsWith('file://')
  // Phone always isolates files per conversation; Tablet uses hybrid mode (session sandbox until a folder is mounted);
  // 2in1 Desktop centers on persistent directory workspaces.
  const usesSessionSandbox = isPhone || (isTablet && !hasDirectoryWorkspace)
  const safeWidth = Number.isFinite(widthVp) ? widthVp : (isPhone ? 390 : 1200)
  return {
    formFactor: formFactor,
    isPhone: isPhone,
    isTablet: isTablet,
    isDesktop: isDesktop,
    usesSessionSandbox: usesSessionSandbox,
    supportsDirectoryWorkspace: !isPhone,
    supportsAttachments: usesSessionSandbox,
    supportsOcrCapture: isPhone || isTablet,
    supportsLocalTodos: true,
    supportsSystemCalendar: true,
    supportsSystemShareIntake: isPhone || isTablet,
    supportsSplitSidebar: !isPhone && safeWidth >= SIDEBAR_BREAKPOINT_VP,
    supportsSplitCanvas: !isPhone && safeWidth >= CANVAS_BREAKPOINT_VP,
    supportsKeyboardShortcuts: !isPhone
  }
}

export const ROLE_TEMPLATES: SkillTemplate[] = [
  {
    id: 'desktop-audit',
    title: '盘点工作区目录与核心资料',
    summary: '列出并阅读当前工作区文件，提炼项目结构、待决问题与下一步建议',
    prompt: '请先列出当前工作区目录，阅读其中的主要文档与表格，梳理出结构摘要、关键结论和待推进事项：',
    requiresTools: true,
    requiresDirectory: true,
    surfaces: ['2in1', 'tablet']
  },
  {
    id: 'desktop-weekly-docx',
    title: '汇总多份资料生成周报文档',
    summary: '综合目录内纪要与进展，在右侧画布预览并生成结构化 Word 周报',
    prompt: '请阅读工作区中的近期记录与材料，汇总成一份结构清晰的「项目周报.docx」（包含本周进展、关键风险与下周计划），先发起确认再创建文档。',
    requiresTools: true,
    requiresDirectory: true,
    surfaces: ['2in1', 'tablet']
  },
  {
    id: 'xlsx-plan',
    title: '生成结构化计划与进度表',
    summary: '使用 create_xlsx 输出可在画布直接网格预览的 Excel 工作表',
    prompt: '请使用 create_xlsx 生成「本周学习计划.xlsx」。表头为日期、学习任务、预计用时和完成状态。安排周一复习笔记 30 分钟、周三练习 45 分钟、周五总结错题 30 分钟，完成状态均填「待开始」。请先发起确认，待我同意后再创建文件。',
    requiresTools: true,
    requiresDirectory: false,
    surfaces: ['phone', 'tablet', '2in1']
  },
  {
    id: 'meeting-todos',
    title: '从会议记录建立本机待办',
    summary: '提炼可执行行动项并经确认后写入待办清单',
    prompt: '请从下面的会议记录中找出行动项和截止时间，先让我核对，再写入本机待办：',
    requiresTools: true,
    requiresDirectory: false,
    surfaces: ['phone', 'tablet', '2in1']
  },
  {
    id: 'schedule-calendar',
    title: '把文字中的约定添加为日程',
    summary: '提取本地起止时间与地点，核对后拉起系统日历编辑页',
    prompt: '请从下面的内容中提取日程标题、开始和结束时间与地点，有缺失先问我，核对后打开系统日历编辑页：',
    requiresTools: true,
    requiresDirectory: false,
    surfaces: ['phone', 'tablet', '2in1']
  },
  {
    id: 'summarize',
    title: '总结长文和聊天记录',
    summary: '提炼要点结论与仍需确认的问题',
    prompt: '请总结下面的材料，用要点列出主要结论，以及还需要确认的问题：',
    requiresTools: false,
    requiresDirectory: false,
    surfaces: ['phone', 'tablet', '2in1']
  },
  {
    id: 'polish',
    title: '润色发给同事的消息',
    summary: '保持原意与时间约定，让表达简明得体',
    prompt: '请把下面的消息改得简明、友好，保留原意与约定时间：',
    requiresTools: false,
    requiresDirectory: false,
    surfaces: ['phone', 'tablet', '2in1']
  },
  {
    id: 'translate',
    title: '翻译并保留原有格式',
    summary: '保留标题、列表、表格与专有名词结构',
    prompt: '请把下面的内容翻译成中文，保留标题、列表与专有名词的格式：',
    requiresTools: false,
    requiresDirectory: false,
    surfaces: ['phone', 'tablet', '2in1']
  },
  {
    id: 'meeting-notes',
    title: '梳理零散的会议笔记',
    summary: '归类为议题、已达成决定与待讨论事项',
    prompt: '请将下面的会议笔记整理为议题、决定和仍待讨论的问题：',
    requiresTools: false,
    requiresDirectory: false,
    surfaces: ['phone', 'tablet', '2in1']
  },
  {
    id: 'difficult-talk',
    title: '准备一次难开口的沟通',
    summary: '生成清晰尊重的沟通提纲与开场白',
    prompt: '请根据下面的背景，帮我准备清晰、尊重对方的沟通提纲，并给出一句开场白：',
    requiresTools: false,
    requiresDirectory: false,
    surfaces: ['phone', 'tablet', '2in1']
  },
  {
    id: 'goal-breakdown',
    title: '把目标拆成可执行步骤',
    summary: '按可用时间给出带优先级的行动步骤',
    prompt: '请根据下面的目标和可用时间，给我一个简单可行的步骤清单，标明优先顺序：',
    requiresTools: false,
    requiresDirectory: false,
    surfaces: ['phone', 'tablet', '2in1']
  }
]

export function templatesForDevice(formFactor: FormFactor, configured: boolean, chatOnly: boolean,
  hasDirectoryWorkspace: boolean): SkillTemplate[] {
  return ROLE_TEMPLATES.filter((item: SkillTemplate): boolean => {
    if (!item.surfaces.includes(formFactor)) return false
    if (item.requiresTools && (!configured || chatOnly)) return false
    if (item.requiresDirectory && !hasDirectoryWorkspace) return false
    return true
  })
}
