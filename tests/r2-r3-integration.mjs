import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { registerHooks, stripTypeScriptTypes } from 'node:module'
registerHooks({
  resolve(specifier, context, next) {
    if (specifier === './Safety') return next('./Safety.ts', context)
    return next(specifier, context)
  }
})
const { packHagentBundle, unpackHagentBundle } = await import('../entry/src/main/ets/files/Office.ts')
import { matchContinuationProfile } from '../entry/src/main/ets/platform/Continuation.ts'
import { appendPhoneText } from '../entry/src/main/ets/platform/Navigation.ts'

const PHONE_TEXT_LIMIT = 12000

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')

function readJson5(filePath) {
  const raw = fs.readFileSync(filePath, 'utf8')
  const cleaned = raw.replace(/,(\s*[}\]])/g, '$1')
  return JSON.parse(cleaned)
}

test('module.json5, form_config.json, and string.json satisfy R2+R3 invariants', () => {
  const moduleJson = readJson5(path.join(root, 'entry/src/main/module.json5'))
  const formConfig = JSON.parse(fs.readFileSync(path.join(root, 'entry/src/main/resources/base/profile/form_config.json'), 'utf8'))
  const stringJson = JSON.parse(fs.readFileSync(path.join(root, 'entry/src/main/resources/base/element/string.json'), 'utf8'))

  const strings = new Map(stringJson.string.map((entry) => [entry.name, entry.value]))

  // 1. EntryAbility continuable: true
  const entryAbility = moduleJson.module.abilities.find((a) => a.name === 'EntryAbility')
  assert.ok(entryAbility, 'EntryAbility must exist')
  assert.equal(entryAbility.continuable, true, 'EntryAbility must set continuable: true')

  // 2. Permissions: MICROPHONE present with valid reason, NO PUBLISH_AGENT_REMINDER
  const perms = moduleJson.module.requestPermissions
  const mic = perms.find((p) => p.name === 'ohos.permission.MICROPHONE')
  assert.ok(mic, 'MICROPHONE permission must be declared')
  assert.equal(mic.reason, '$string:microphone_reason')
  assert.ok(strings.get('microphone_reason'), 'microphone_reason string must exist')
  assert.equal(
    perms.some((p) => p.name === 'ohos.permission.PUBLISH_AGENT_REMINDER'),
    false,
    'PUBLISH_AGENT_REMINDER must NOT be declared (ACL restricted)'
  )

  // 3. sendData URIs expanded for images and office/pdf/generic files
  const sendDataSkill = entryAbility.skills.find((s) => Array.isArray(s.actions) && s.actions.includes('ohos.want.action.sendData'))
  assert.ok(sendDataSkill, 'sendData skill must exist')
  const utds = new Set(sendDataSkill.uris.map((u) => u.utd))
  for (const required of [
    'general.text',
    'general.plain-text',
    'general.hyperlink',
    'general.image',
    'com.adobe.pdf',
    'org.openxmlformats.wordprocessingml.document',
    'org.openxmlformats.spreadsheetml.sheet',
    'org.openxmlformats.presentationml.presentation',
    'general.file'
  ]) {
    assert.ok(utds.has(required), `sendData skill must include ${required}`)
  }

  // 4. EntryFormAbility registered and form_config.json src exists on disk
  const formAbility = moduleJson.module.extensionAbilities.find((e) => e.name === 'EntryFormAbility')
  assert.ok(formAbility, 'EntryFormAbility must be registered')
  assert.equal(formAbility.type, 'form')
  assert.ok(fs.existsSync(path.join(root, 'entry/src/main', formAbility.srcEntry)), 'EntryFormAbility srcEntry must exist')
  assert.ok(strings.get('widget_display_name'), 'widget_display_name string must exist')
  assert.ok(strings.get('widget_desc'), 'widget_desc string must exist')

  assert.ok(Array.isArray(formConfig.forms) && formConfig.forms.length > 0)
  for (const form of formConfig.forms) {
    const srcPath = path.join(root, 'entry/src/main', form.src)
    assert.ok(fs.existsSync(srcPath), `form src must exist on disk: ${srcPath}`)
  }
})

test('Index.ets routes share-image, share-file, share-bundle, and voice inputs in phone queue', () => {
  const source = fs.readFileSync(path.join(root, 'entry/src/main/ets/pages/Index.ets'), 'utf8')
  const start = source.indexOf('  private enqueuePhoneInput(')
  const end = source.indexOf('  private async recognizePhoneImage(')
  assert.ok(start > 0 && end > start, 'phone-page.mjs slice anchors must remain intact')
  const slice = stripTypeScriptTypes(`class __S__ { ${source.slice(start, end)} }`).replace(/^class __S__ \{/, '').replace(/\}\s*$/, '')

  const methods = new Function('appendPhoneText', 'PHONE_TEXT_LIMIT', `
    return class TestPage {
      phoneInputs = []
      phoneInboxFull = false
      mobile = true
      formFactor = 'phone'
      ready = true
      running = false
      busy = false
      pending = ''
      editIndex = -1
      discardDraft = false
      taskAction = ''
      panel = ''
      shareRecoveryText = ''
      activeId = 0
      draft = ''
      attachments = []
      events = []
      openSharedImage(input) { this.events.push(['share-image', input.uri]) }
      openSharedFile(input) { this.events.push(['share-file', input.uri]) }
      openSharedBundle(input) { this.events.push(['share-bundle', input.uri]) }
      openVoiceShortcut() { this.events.push(['voice', '']) }
      openIntake(input) { this.events.push(['intake', input.kind]) }
      openUtility(name) { this.events.push(['utility', name]) }
      showTodos() { this.events.push(['todos', '']) }
      newTask() { this.events.push(['new', '']) }
      ${slice}
    }
  `)(appendPhoneText, PHONE_TEXT_LIMIT)

  const page = new methods()
  page.enqueuePhoneInput({ kind: 'share-image', text: 'photo.jpg', uri: 'file://photo.jpg' })
  page.enqueuePhoneInput({ kind: 'share-file', text: 'report.pdf', uri: 'file://report.pdf' })
  page.enqueuePhoneInput({ kind: 'share-bundle', text: 'task.hagent.zip', uri: 'file://task.hagent.zip' })
  page.enqueuePhoneInput({ kind: 'voice', text: '' })

  assert.deepEqual(page.events, [
    ['share-image', 'file://photo.jpg'],
    ['share-file', 'file://report.pdf'],
    ['share-bundle', 'file://task.hagent.zip'],
    ['voice', '']
  ])
})

test('Cross-device round-trip: packHagentBundle -> unpackHagentBundle -> matchContinuationProfile', () => {
  const xlsxBytes = new Uint8Array([0x50, 0x4b, 0x03, 0x04, 0x01, 0x02, 0x03, 0x04])
  const pdfBytes = new Uint8Array([0x25, 0x50, 0x44, 0x46, 0x2d, 0x31, 0x2e, 0x34])
  const manifest = {
    version: 1,
    title: '跨端季度总结',
    draft: '请核对第二页表格数据',
    turnsJson: JSON.stringify([
      { role: 'user', content: '汇总本季 XLSX 和 PDF 材料' },
      { role: 'assistant', content: '已生成初步汇总。' }
    ]),
    steps: ['10:00:00   读取文件  ·  完成'],
    modelAddress: 'https://api.example.com/v1/',
    modelId: 'gpt-4o-mini',
    chatOnly: false,
    files: ['q1.xlsx', 'summary.pdf']
  }
  const files = [
    { path: 'q1.xlsx', data: xlsxBytes },
    { path: 'summary.pdf', data: pdfBytes }
  ]

  const packed = packHagentBundle(manifest, files)
  const unpacked = unpackHagentBundle(packed)

  assert.equal(unpacked.manifest.title, '跨端季度总结')
  assert.equal(JSON.parse(unpacked.manifest.turnsJson).length, 2)
  assert.equal(unpacked.files.length, 2)
  assert.deepEqual(unpacked.files[0].data, xlsxBytes)
  assert.deepEqual(unpacked.files[1].data, pdfBytes)

  const matched = matchContinuationProfile([
    { id: 'p1', address: 'https://other.example.com/v1', model: 'other', chatOnly: false },
    { id: 'p2', address: 'https://api.example.com/v1', model: 'gpt-4o-mini', chatOnly: false }
  ], {
    address: unpacked.manifest.modelAddress,
    model: unpacked.manifest.modelId,
    chatOnly: unpacked.manifest.chatOnly
  })
  assert.equal(matched?.id, 'p2')
})
