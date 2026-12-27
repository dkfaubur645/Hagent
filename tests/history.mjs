import assert from 'node:assert/strict'
import { test } from 'node:test'
import { DatabaseSync } from 'node:sqlite'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { historyPlatform } from './support/history-rdb.mjs'

test('session order, SQL parameters, interruption recovery and clearing', async () => {
  const db = new DatabaseSync(':memory:')
  try {
    const History = historyPlatform(db)
    const history = await History.open({})
    const config = {model:'demo',address:'https://example.org/v1',search:'',uri:'',chatOnly:true}
    await history.save(config)
    const prompt = "测试引号 ' ; DROP TABLE tasks; --"
    await history.begin(7, prompt, 'original')
    await history.add(7, 'audit', '允许本次')
    await history.finish(7, 'assistant', '已完成')
    await history.begin(7, '第二轮', 'original')
    const restart = await History.open({})
    assert.deepEqual(restart.config(), config)
    assert.deepEqual(await restart.list(), [{id:7,title:prompt}])
    const past = await restart.load(7)
    assert.deepEqual(past.steps, ['允许本次'])
    assert.deepEqual(past.turns.map(t => t.role), ['user','assistant','user','notice'])
    assert.equal(past.scope, 'original')
    assert.match(past.turns.at(-1).content, /中断/)
    await restart.begin(9, '待发附件内容', 'mobile', true)
    assert.deepEqual((await restart.load(9)).turns, [])
    await restart.abortPrepared(9, '准备失败')
    assert.deepEqual((await restart.load(9)).turns, [{role:'notice',content:'准备失败'}])
    await restart.begin(9, '正式提交', 'mobile', true)
    await restart.publishPrepared(9)
    await restart.finish(9, 'assistant', '完成')
    assert.deepEqual((await restart.load(9)).turns.map(t=>t.role), ['notice','user','assistant'])
    await restart.begin(9, '中断且未公布的附件', 'mobile', true)
    const recovered = await History.open({})
    assert.ok(!(await recovered.load(9)).turns.some(t=>t.content === '中断且未公布的附件'))
    await restart.clearTasks()
    assert.deepEqual(await restart.list(), [])
    assert.deepEqual((await restart.load(7)).turns, [])
    assert.deepEqual(restart.config(), config)
  } finally { db.close() }
})

test('first write is isolated from pooled reads and continuation verifies scope and idle state', async () => {
  const root = await mkdtemp(join(tmpdir(), 'hagent-history-'))
  const path = join(root, 'office.db')
  const writer = new DatabaseSync(path)
  writer.exec('PRAGMA journal_mode=WAL')
  const reader = new DatabaseSync(path, { readOnly: true })
  const otherWriter = new DatabaseSync(path)
  const reachedEntries = Promise.withResolvers()
  const allowWrite = Promise.withResolvers()
  let pending
  try {
    const History = historyPlatform(writer, {
      reader,
      async beforeExecute(sql, args) {
        if (sql.startsWith('INSERT INTO entries') && args[2] === '初次发送') {
          reachedEntries.resolve()
          await allowWrite.promise
        }
      }
    })
    const history = await History.open({})
    const other = await historyPlatform(otherWriter, { reader }).open({})
    pending = history.begin(12, '初次发送', 'scope-a')
    await Promise.race([
      reachedEntries.promise,
      pending.then(() => assert.fail('test did not reach the transaction write'))
    ])
    assert.deepEqual(await history.list(), [], 'pooled reader cannot see the inserted task before commit')
    assert.equal(writer.prepare('SELECT scope FROM tasks WHERE id=12').get().scope, 'scope-a')
    await assert.rejects(other.begin(12, '并发消息', 'scope-b'), /无法保存任务/)
    await assert.rejects(other.rebindScope(12, 'scope-a', 'scope-b'), /locked/)
    allowWrite.resolve()
    await pending

    await assert.rejects(history.begin(12, '重复发送', 'scope-a'), /无法保存任务/)
    await history.finish(12, 'assistant', '已收到')
    await assert.rejects(history.begin(12, '错误范围', 'scope-b'), /无法保存任务/)
    await history.begin(12, '正确续写', 'scope-a')
    await history.finish(12, 'assistant', '已续写')
    assert.deepEqual((await history.load(12)).turns.map(turn => turn.content), ['初次发送', '已收到', '正确续写', '已续写'])
    assert.deepEqual(await history.list(), [{ id: 12, title: '初次发送' }])

    await history.rebindScope(12, 'scope-a', 'scope-b')
    await assert.rejects(history.begin(12, '旧范围', 'scope-a'), /无法保存任务/)
    await history.begin(12, '迁移后续写', 'scope-b')
    assert.equal((await history.load(12)).scope, 'scope-b')

    writer.exec("CREATE TRIGGER reject_running BEFORE INSERT ON entries WHEN new.task=13 AND new.role='running' BEGIN SELECT RAISE(ABORT, 'simulated write failure'); END")
    await assert.rejects(history.begin(13, '写入失败', 'scope-a'), /无法保存任务/)
    assert.equal(reader.prepare('SELECT count(*) AS count FROM tasks WHERE id=13').get().count, 0)
    assert.equal(reader.prepare('SELECT count(*) AS count FROM entries WHERE task=13').get().count, 0)
  } finally {
    allowWrite.resolve()
    await pending?.catch(() => {})
    otherWriter.close()
    reader.close()
    writer.close()
    await rm(root, { recursive: true, force: true })
  }
})

test('local todos persist independently of chat and support completion, reopening and deletion', async () => {
  const root = await mkdtemp(join(tmpdir(), 'hagent-todos-'))
  const path = join(root, 'office.db')
  let db = new DatabaseSync(path)
  try {
    const history = await historyPlatform(db).open({})
    assert.deepEqual(await history.listTodos(), [])
    assert.equal(await history.addTodos([' 报告📎 ', '报告📎', "Review 'quote'", '发出邀请']), 3)
    assert.equal(await history.addTodos(['报告📎', ' 发出邀请 ']), 0)
    const initial = await history.listTodos()
    assert.deepEqual(initial.map(todo => todo.text), ['发出邀请', "Review 'quote'", '报告📎'])
    const [invite, review, report] = initial
    assert.ok(initial.every(todo => todo.id > 0 && todo.created > 0 && !todo.done))

    await history.setTodoDone(invite.id, true)
    assert.equal(await history.addTodos(['发出邀请']), 0, 'completed todos still deduplicate')
    assert.deepEqual((await history.listTodos()).map(todo => [todo.id, todo.done]),
      [[review.id, false], [report.id, false], [invite.id, true]])
    await history.begin(1, '清除这条聊天', 'scope')
    await history.finish(1, 'assistant', '聊天回复')
    await history.clearTasks()
    assert.deepEqual(await history.list(), [])

    db.close()
    db = new DatabaseSync(path)
    const restarted = await historyPlatform(db).open({})
    assert.deepEqual((await restarted.listTodos()).map(todo => [todo.id, todo.done]),
      [[review.id, false], [report.id, false], [invite.id, true]])
    await restarted.setTodoDone(invite.id, false)
    await restarted.setTodoDone(report.id, true)
    await restarted.clearDoneTodos()
    assert.deepEqual(await restarted.listTodos(), [invite, review])
    await restarted.deleteTodo(review.id)
    assert.deepEqual(await restarted.listTodos(), [invite])
    assert.equal(await restarted.addTodos(['报告📎']), 1)
    assert.ok((await restarted.listTodos())[0].id > report.id)
  } finally {
    db.close()
    await rm(root, { recursive: true, force: true })
  }
})

test('invalid input, capacity overflow and storage failure leave every todo batch atomic', async () => {
  const db = new DatabaseSync(':memory:')
  try {
    const history = await historyPlatform(db).open({})
    for (const invalid of [[], null, ['有效', '  '], ['有效', 42], ['无\n效'], ['无\u202e效'],
      ['📎'.repeat(201)], Array(31).fill('相同')]) {
      await assert.rejects(history.addTodos(invalid))
    }
    await assert.rejects(history.setTodoDone(1.5, true))
    await assert.rejects(history.setTodoDone(1, 'true'))
    await assert.rejects(history.deleteTodo(0))
    assert.deepEqual(await history.listTodos(), [])
    db.exec("CREATE TRIGGER reject_item BEFORE INSERT ON local_todos WHEN new.text='出错' BEGIN SELECT RAISE(ABORT, 'simulated todo write failure'); END")
    await assert.rejects(history.addTodos(['先写入', '出错', '后写入']), /simulated todo write failure/)
    assert.deepEqual(await history.listTodos(), [])
    assert.equal(await history.addTodos(['📎'.repeat(200)]), 1)

    for (let batch = 0; batch < 10; batch++) {
      const items = Array.from({ length: batch === 9 ? 28 : 30 }, (_, index) => '清单 ' + batch + '/' + index)
      assert.equal(await history.addTodos(items), items.length)
    }
    assert.equal((await history.listTodos()).length, 299)
    await assert.rejects(history.addTodos(['超限甲', '超限乙']), /300/)
    assert.equal((await history.listTodos()).length, 299)
    assert.equal(await history.addTodos(['清单 0/0', '最后一项', '最后一项']), 1)
    assert.equal(await history.addTodos(['最后一项']), 0)
    assert.equal((await history.listTodos()).length, 300)
  } finally { db.close() }
})
