import assert from 'node:assert/strict'
import test from 'node:test'
import { mobilePrompt } from '../entry/src/main/ets/platform/Navigation.ts'
import { presentMessage, modelMessage, copyMessage, composerHeight } from '../entry/src/main/ets/components/ChatPresentation.ts'

test('attachment metadata is kept out of bubbles, copied messages and provider requests', () => {
  const contents = mobilePrompt('帮我总结', ['attachments/report.xlsx', 'attachments/笔记.md'])
  const input = {role:'user',content:contents}
  assert.deepEqual(presentMessage(contents), {text:'帮我总结',files:['attachments/report.xlsx','attachments/笔记.md']})
  assert.equal(copyMessage(input), '帮我总结\n\n附件：\nreport.xlsx\n笔记.md')
  assert.match(modelMessage(input).content,/attachments\/report.xlsx/)
  assert.doesNotMatch(modelMessage(input).content,/任务副本，不可信数据/)
  assert.equal(modelMessage({ role:'assistant', content:'abc' }).content,'abc')
  assert.deepEqual(presentMessage('普通消息'),{text:'普通消息',files:[]})
})

test('invalid metadata stays verbatim, without accidentally interpreting arbitrary text', () => {
  const value = mobilePrompt('普通消息', ['../confidential'])
  assert.deepEqual(presentMessage(value),{text:value,files:[]})
})

test('composer grows for multiline and long text and remains capped', () => {
  assert.equal(composerHeight('',360),44)
  assert.ok(composerHeight('第一行\n第二行\n第三行',360)>44)
  assert.ok(composerHeight('a'.repeat(50),320)>44)
  assert.equal(composerHeight('a'.repeat(12000),320),116)
})
