import assert from 'node:assert/strict'
import test from 'node:test'
import { checklistParts, makeIntakeDraft, parseTodoDraft } from '../entry/src/main/ets/components/PhonePanelText.ts'

test('todo review accepts edited lines and deduplicates copied checklist syntax', () => {
  assert.deepEqual(parseTodoDraft('  - [ ] 确认日程\r\n\r\n2. 带上合同\r- 确认日程\n• 询问预算'), {
    items: ['确认日程', '带上合同', '询问预算'],
    error: ''
  })
  assert.deepEqual(parseTodoDraft('1. 12. 保留数字前缀\n不带序号'), {
    items: ['12. 保留数字前缀', '不带序号'],
    error: ''
  })
})

test('todo validation keeps an invalid batch out of storage', () => {
  const item = '📝'.repeat(200)
  assert.deepEqual(parseTodoDraft(item), { items: [item], error: '' })
  assert.deepEqual(parseTodoDraft('短待办\n' + item + '字'), { items: [], error: '第 2 行超过 200 个字符。' })
  assert.match(parseTodoDraft('隐\u202e藏').error, /第 1 行/)
  assert.match(parseTodoDraft('- [ ]\n\t\n').error, /至少/)
  const batch = Array.from({ length: 30 }, (_, index) => '任务 ' + index).join('\n')
  assert.equal(parseTodoDraft(batch + '\n任务 0').items.length, 30)
  assert.deepEqual(parseTodoDraft(batch + '\n另一项'), { items: [], error: '每次最多保存 30 项待办。' })
})

test('checklist sharing keeps the status of every item', () => {
  assert.deepEqual(checklistParts([
    { text: '预约会面', done: false },
    { text: '整理合约', done: true }
  ]), ['我的待办\n\n待完成 · 预约会面\n已完成 · 整理合约'])
})

test('a maximum-size checklist is shared in chunks without splitting any item', () => {
  const items = Array.from({ length: 300 }, (_, index) => ({
    text: '📝'.repeat(196) + index.toString(),
    done: index % 2 === 0
  }))
  const parts = checklistParts(items)
  assert.equal(parts.length, 4)
  assert.ok(parts.every(part => part.length <= 40000))
  const lines = parts.flatMap(part => part.split('\n').slice(2))
  assert.deepEqual(lines, items.map(item => (item.done ? '已完成 · ' : '待完成 · ') + item.text))
})

test('intake preserves the edited content and counts added instructions against capacity', () => {
  const raw = '  第一行\n 第二行  '
  assert.deepEqual(makeIntakeDraft(raw, '', 12000), { text: raw, error: '' })
  for (const [intent, label] of [['summarize', '总结'], ['translate', '翻译成中文']]) {
    const draft = makeIntakeDraft(raw, intent, 12000)
    assert.equal(draft.error, '')
    assert.ok(draft.text.includes(label))
    assert.ok(draft.text.endsWith('\n\n' + raw))
  }
  const limit = '一'.repeat(12000)
  assert.equal(makeIntakeDraft(limit, '', 12000).text.length, 12000)
  assert.deepEqual(makeIntakeDraft(limit, 'summarize', 12000), {
    text: '',
    error: '内容超过 12000 字，请缩短正文或改为仅插入正文。'
  })
  assert.match(makeIntakeDraft('  \n ', 'translate', 12000).error, /保留/)
})
