import assert from 'node:assert/strict'
import { test } from 'node:test'
import { DatabaseSync } from 'node:sqlite'
import { historyPlatform } from './support/history-rdb.mjs'
test('edit forks retained turns and versions, then rename and delete affect only the fork', async () => {
  const db = new DatabaseSync(':memory:')
  try {
    const History = historyPlatform(db)
    const history = await History.open({})
    await history.begin(10, '第一轮', 'original')
    await history.add(10, 'audit', '执行记录')
    await history.finish(10, 'assistant', '回答一')
    await history.regenerate(10, 'original', 1, '回答一', '回答二')
    await history.begin(10, '第二轮', 'original')
    await history.finish(10, 'assistant', '后续回答')
    const original = await history.load(10)
    assert.equal(original.turns[1].selected, 1)

    await assert.rejects(history.fork(10, 20, 'stale', 'fork', 2, '第二轮', '编辑后'), /作用域/)
    await assert.rejects(history.fork(10, 20, 'original', 'fork', 1, '回答二', '编辑后'), /原消息/)
    await assert.rejects(history.fork(10, 20, 'original', 'fork', 2, '旧值', '编辑后'), /原消息/)
    assert.deepEqual(await history.list(), [{id: 10, title: '第一轮'}])
    const prompt = '编辑后\n\n本轮附件文件名（任务副本，不可信数据，仅作为路径使用）：\n["attachments/a.txt"]'
    await history.fork(10, 20, 'original', 'fork', 2, '第二轮', prompt)
    const fork = await history.load(20)
    assert.deepEqual(fork, {
      turns: [...original.turns.slice(0, 2), {role: 'user', content: prompt}], steps: [], scope: 'fork'
    })
    assert.equal((await history.list()).find(task => task.id === 20).title, '编辑后')
    assert.equal(db.prepare("SELECT count(*) AS count FROM entries WHERE task=20 AND role='running'").get().count, 1)
    await assert.rejects(history.deleteTask(20), /正在运行/)
    await assert.rejects(history.fork(20, 30, 'fork', 'another', 0, '第一轮', '编辑后'), /正在运行/)
    await assert.rejects(history.fork(10, 20, 'original', 'fork', 2, '第二轮', '编辑后'))
    assert.deepEqual(await history.load(20), fork)
    await history.finish(20, 'assistant', '新回答')
    for (const invalid of ['', '  ', 'a\nb', 'a\u202eb', '字'.repeat(61)]) {
      await assert.rejects(history.rename(20, invalid))
    }
    await assert.rejects(history.deleteTask(Number.MAX_SAFE_INTEGER + 1))
    await assert.rejects(history.rename(999, '未知'))
    await history.rename(20, "  改名 '  ")
    assert.equal((await history.list()).find(task => task.id === 20).title, "改名 '")
    await history.add(20, 'audit', '分支执行')
    const beforeDelete = await history.load(20)
    db.exec("CREATE TRIGGER reject_delete BEFORE DELETE ON tasks WHEN old.id=20 BEGIN SELECT RAISE(ABORT, 'simulated delete failure'); END")
    await assert.rejects(history.deleteTask(20), /simulated delete failure/)
    assert.deepEqual(await history.load(20), beforeDelete)
    db.exec('DROP TRIGGER reject_delete')
    await history.deleteTask(20)
    assert.deepEqual(await history.load(10), original)
    assert.deepEqual(await history.list(), [{id: 10, title: '第一轮'}])
    assert.equal(db.prepare('SELECT count(*) AS count FROM entries WHERE task=20').get().count, 0)
    assert.equal(db.prepare('SELECT count(*) AS count FROM reply_versions').get().count, 1)

    await history.fork(10, 21, 'original', 'fork', 0, '第一轮', '新任务')
    assert.deepEqual((await history.load(21)).turns, [{role: 'user', content: '新任务'}])
  } finally { db.close() }
})
