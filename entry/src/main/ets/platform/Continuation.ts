export const CONTINUATION_KEY = 'hagent.continuation.v1'
export const MAX_CONTINUATION_CHARS = 110000
const MAX_DRAFT_CHARS = 12000
const MAX_STEPS_COUNT = 30
const MAX_TITLE_CHARS = 120
const MAX_STEP_CHARS = 240
const MAX_HINT_CHARS = 200

export interface ContinuationModelHint {
  address: string
  model: string
  chatOnly: boolean
}

export interface ContinuationTurn {
  role: string
  content: string
}

export interface ContinuationPayload {
  version: number
  title: string
  draft: string
  turns: ContinuationTurn[]
  steps: string[]
  modelHint: ContinuationModelHint
  truncated: boolean
  timestamp: number
}

export interface ContinuationInput {
  title: string
  draft: string
  turns: ContinuationTurn[]
  steps: string[]
  modelHint: ContinuationModelHint
}

export interface ContinuationProfile {
  id: string
  address: string
  model: string
  chatOnly: boolean
}

function normalizeEndpoint(value: string): string {
  return value.trim().replace(/\/+$/, '').toLowerCase()
}

function normalizeModel(value: string): string {
  return value.trim().toLowerCase()
}

function validRole(role: string): boolean {
  return role === 'user' || role === 'assistant' || role === 'notice'
}

export function encodeContinuationPayload(input: ContinuationInput): string {
  const title = typeof input.title === 'string' ? input.title.slice(0, MAX_TITLE_CHARS) : ''
  const draft = typeof input.draft === 'string' ? input.draft.slice(0, MAX_DRAFT_CHARS) : ''
  const modelHint: ContinuationModelHint = {
    address: typeof input.modelHint?.address === 'string' ? input.modelHint.address.trim().slice(0, MAX_HINT_CHARS) : '',
    model: typeof input.modelHint?.model === 'string' ? input.modelHint.model.trim().slice(0, MAX_HINT_CHARS) : '',
    chatOnly: input.modelHint?.chatOnly === true
  }
  const steps: string[] = []
  if (Array.isArray(input.steps)) {
    const start = Math.max(0, input.steps.length - MAX_STEPS_COUNT)
    for (let i = start; i < input.steps.length; i++) {
      const item = input.steps[i]
      if (typeof item === 'string') steps.push(item.slice(0, MAX_STEP_CHARS))
    }
  }
  const turns: ContinuationTurn[] = []
  if (Array.isArray(input.turns)) {
    for (const turn of input.turns) {
      if (turn && typeof turn.role === 'string' && validRole(turn.role) && typeof turn.content === 'string') {
        turns.push({ role: turn.role, content: turn.content })
      }
    }
  }
  let truncated = false
  const timestamp = Date.now()
  let payload: ContinuationPayload = {
    version: 1,
    title: title,
    draft: draft,
    turns: turns,
    steps: steps,
    modelHint: modelHint,
    truncated: truncated,
    timestamp: timestamp
  }
  let encoded = JSON.stringify(payload)
  while (encoded.length > MAX_CONTINUATION_CHARS && turns.length > 0) {
    turns.shift()
    truncated = true
    payload = {
      version: 1,
      title: title,
      draft: draft,
      turns: turns,
      steps: steps,
      modelHint: modelHint,
      truncated: truncated,
      timestamp: timestamp
    }
    encoded = JSON.stringify(payload)
  }
  if (encoded.length > MAX_CONTINUATION_CHARS) {
    payload = {
      version: 1,
      title: title.slice(0, 60),
      draft: draft.slice(0, 4000),
      turns: [],
      steps: [],
      modelHint: modelHint,
      truncated: true,
      timestamp: timestamp
    }
    encoded = JSON.stringify(payload)
  }
  return encoded
}

export function decodeContinuationPayload(raw: string): ContinuationPayload | undefined {
  if (typeof raw !== 'string' || !raw.length || raw.length > MAX_CONTINUATION_CHARS) {
    return undefined
  }
  let parsed: ContinuationPayload
  try {
    parsed = JSON.parse(raw) as ContinuationPayload
  } catch (_) {
    return undefined
  }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return undefined
  if (parsed.version !== 1) return undefined
  if (typeof parsed.title !== 'string' || typeof parsed.draft !== 'string') return undefined
  if (!Array.isArray(parsed.turns) || !Array.isArray(parsed.steps)) return undefined
  if (!parsed.modelHint || typeof parsed.modelHint !== 'object') return undefined
  if (typeof parsed.modelHint.address !== 'string' || typeof parsed.modelHint.model !== 'string' ||
    typeof parsed.modelHint.chatOnly !== 'boolean') {
    return undefined
  }
  const turns: ContinuationTurn[] = []
  for (const turn of parsed.turns) {
    if (!turn || typeof turn !== 'object' || typeof turn.role !== 'string' || !validRole(turn.role) ||
      typeof turn.content !== 'string') {
      return undefined
    }
    turns.push({ role: turn.role, content: turn.content })
  }
  const steps: string[] = []
  for (const step of parsed.steps) {
    if (typeof step !== 'string') return undefined
    steps.push(step)
  }
  return {
    version: 1,
    title: parsed.title,
    draft: parsed.draft,
    turns: turns,
    steps: steps,
    modelHint: {
      address: parsed.modelHint.address,
      model: parsed.modelHint.model,
      chatOnly: parsed.modelHint.chatOnly
    },
    truncated: parsed.truncated === true,
    timestamp: typeof parsed.timestamp === 'number' && Number.isFinite(parsed.timestamp) ? parsed.timestamp : 0
  }
}

export function matchContinuationProfile<T extends ContinuationProfile>(
  profiles: T[],
  hint: ContinuationModelHint
): T | undefined {
  const targetAddress = normalizeEndpoint(hint.address)
  const targetModel = normalizeModel(hint.model)
  if (!targetAddress || !targetModel) return undefined
  let fallback: T | undefined = undefined
  for (const profile of profiles) {
    if (normalizeEndpoint(profile.address) === targetAddress && normalizeModel(profile.model) === targetModel) {
      if (profile.chatOnly === hint.chatOnly) return profile
      if (!fallback) fallback = profile
    }
  }
  return fallback
}

type CaptureCallback = () => string
type RestoreCallback = (payload: ContinuationPayload) => void

let activeCapture: CaptureCallback | undefined = undefined
let activeRestore: RestoreCallback | undefined = undefined
let pendingPayload: ContinuationPayload | undefined = undefined

export function registerContinuationSource(capture: CaptureCallback, restore: RestoreCallback): void {
  activeCapture = capture
  activeRestore = restore
  if (pendingPayload) {
    const queued = pendingPayload
    pendingPayload = undefined
    restore(queued)
  }
}

export function unregisterContinuationSource(): void {
  activeCapture = undefined
  activeRestore = undefined
}

export function captureContinuationState(): string {
  if (!activeCapture) return ''
  try {
    return activeCapture()
  } catch (_) {
    return ''
  }
}

export function deliverContinuationWant(parameters: Record<string, Object> | undefined): boolean {
  if (!parameters) return false
  const raw = parameters[CONTINUATION_KEY]
  if (typeof raw !== 'string') return false
  const payload = decodeContinuationPayload(raw)
  if (!payload) return false
  if (activeRestore) {
    activeRestore(payload)
  } else {
    pendingPayload = payload
  }
  return true
}
