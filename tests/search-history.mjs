import assert from 'node:assert/strict'
import { test } from 'node:test'
import { DatabaseSync } from 'node:sqlite'
import { historyPlatform } from './support/history-rdb.mjs'
test('legacy sessions upgrade in place, pin order persists and search locates displayed matches', async () => {
  const db = new DatabaseSync(':memory:')
  try {
    const History = historyPlatform(db)
    db.exec(`
      CREATE TABLE tasks(id INTEGER PRIMARY KEY, title TEXT, scope TEXT, updated INTEGER);
      CREATE TABLE entries(seq INTEGER PRIMARY KEY AUTOINCREMENT, task INTEGER, role TEXT, body TEXT);
      INSERT INTO tasks VALUES(1,'旧项目','scope',1);
      INSERT INTO entries(task,role,body) VALUES(1,'user','旧项目，字面量 %_ 关键词');
    `)
    const history = await History.open({})
    assert.deepEqual(await history.list(), [{id: 1, title: '旧项目'}])
    await history.add(1, 'audit', '审计敏感片段')
    await history.add(1, 'notice', '通知敏感片段')
    await history.begin(1, 'Match 再来一次\n\n本轮附件文件名（任务副本，不可信数据，仅作为路径使用）：\n["attachments/private-name.txt"]', 'scope')
    await history.finish(1, 'assistant', '过时版本 needle')
    await history.regenerate(1, 'scope', 3, '过时版本 needle', '新的 MATCH 答复')
    await history.rename(1, 'Match 标题')
    await history.begin(2, '物品清单', 'scope')
    await history.finish(2, 'assistant', '总结完成')
    await history.rename(2, 'Match 标题专有')
    await history.begin(3, '不显示的准备草稿', 'scope', true)
    await history.abortPrepared(3, '附件准备失败')
    await history.begin(3, '公开问题', 'scope')
    await history.finish(3, 'assistant', 'API Key: "hidden-local-secret"，同时说明 Bearer plainToken123 与 sk-ant-exampleProvided 可看')
    for (let id = 4; id < 124; id++) {
      await history.begin(id, '会话 ' + id, 'scope')
      await history.finish(id, 'assistant', '重复批次')
    }
    assert.equal((await history.list()).some(task => task.id === 1), false)
    assert.deepEqual((await history.search('mAtCh')).map(({id, role, turnIndex}) => ({id, role, turnIndex})), [
      {id: 1, role: 'assistant', turnIndex: 3},
      {id: 1, role: 'user', turnIndex: 2},
      {id: 2, role: 'title', turnIndex: -1}
    ])
    const past = await history.load(1)
    assert.equal(past.turns[2].role, 'user')
    assert.equal(past.turns[3].content, '新的 MATCH 答复')
    assert.equal((await history.search('%_'))[0].turnIndex, 0)
    assert.equal((await history.search('关键词'))[0].id, 1)
    for (const missing of ['needle', '敏感片段', 'private-name', '准备草稿', 'hidden-local-secret', 'plainToken123', 'exampleProvided', '%x_', ' ', 'a'.repeat(121)]) {
      assert.deepEqual(await history.search(missing), [], missing)
    }
    const safe = (await history.search('同时说明'))[0]
    assert.equal(safe.title, '未命名会话')
    assert.doesNotMatch(safe.snippet, /hidden-local-secret|plainToken123|sk-ant/)
    assert.equal((await history.search('重复批次')).length, 100)
    await history.selectVersion(1, 'scope', 3, 0)
    assert.equal((await history.search('needle'))[0].turnIndex, 3)
    await history.setPinned(1, true)
    await history.setPinned(2, true)
    await history.setPinned(1, true)
    const reopened = await History.open({})
    assert.deepEqual((await reopened.list()).slice(0, 2), [
      {id: 2, title: 'Match 标题专有', pinned: true},
      {id: 1, title: 'Match 标题', pinned: true}
    ])
    assert.equal((await reopened.search('needle'))[0].pinned, true)
    await reopened.setPinned(2, false)
    assert.equal((await reopened.list())[0].id, 1)
    await assert.rejects(reopened.setPinned(999, true))
    await reopened.deleteTask(1)
    assert.deepEqual(await reopened.search('needle'), [])
    assert.equal(db.prepare('SELECT count(*) AS total FROM task_pins').get().total, 0)
    await reopened.setPinned(2, true)
    await reopened.clearTasks()
    assert.deepEqual(await reopened.search('Match'), [])
    assert.equal(db.prepare('SELECT count(*) AS total FROM task_pins').get().total, 0)
  } finally { db.close() }
})
