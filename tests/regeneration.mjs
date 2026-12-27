import assert from 'node:assert/strict';
import { test } from 'node:test';
import { DatabaseSync } from 'node:sqlite';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { Agent, CancelToken } from '../entry/src/main/ets/core/Agent.ts';
import { historyPlatform } from './support/history-rdb.mjs';

const regenerationSource = await readFile(new URL('../entry/src/main/ets/platform/Regeneration.ts', import.meta.url), 'utf8');
const regenerationCode = stripTypeScriptTypes(regenerationSource.slice(regenerationSource.indexOf('export function canRegenerate')).replace(/export /g, ''));
const { canRegenerate, regenerationHistory } = Function(regenerationCode + '\nreturn {canRegenerate,regenerationHistory}')();

function platform(db) {
  let failEntryUpdate = false;
  const History = historyPlatform(db, {
    beforeExecute(sql) {
      if (failEntryUpdate && sql.startsWith('UPDATE entries SET body=')) throw new Error('simulated storage failure');
    }
  });
  return {History, failUpdate(value) {failEntryUpdate = value;}};
}

async function submit(history, id, prompt, answer, scope = 'folder') {
  await history.begin(id, prompt, scope);
  await history.finish(id,'assistant',answer);
}

test('migrates legacy rows and persists versions and selected answer after reopen', async () => {
  const db = new DatabaseSync(':memory:');
  try {
    db.exec("CREATE TABLE tasks(id INTEGER PRIMARY KEY,title TEXT,scope TEXT,updated INTEGER); CREATE TABLE entries(seq INTEGER PRIMARY KEY AUTOINCREMENT,task INTEGER,role TEXT,body TEXT); INSERT INTO tasks VALUES(9,'旧会话','folder',1); INSERT INTO entries(task,role,body) VALUES(9,'user','问题'),(9,'assistant','旧答案')");
    const {History} = platform(db);
    const history = await History.open({});
    assert.deepEqual((await history.load(9)).turns,[{role:'user',content:'问题'},{role:'assistant',content:'旧答案'}]);
    await history.add(9,'audit','原始审计');
    assert.deepEqual(await history.regenerate(9,'folder',1,'旧答案','新答案'),
      {role:'assistant',content:'新答案',versions:['旧答案','新答案'],selected:1});
    const selected = await history.selectVersion(9,'folder',1,0);
    assert.deepEqual(selected,{role:'assistant',content:'旧答案',versions:['旧答案','新答案'],selected:0});
    assert.deepEqual(await history.regenerate(9,'folder',1,'旧答案','第三个答案'),
      {role:'assistant',content:'第三个答案',versions:['旧答案','新答案','第三个答案'],selected:2});
    await history.selectVersion(9,'folder',1,1);
    const restarted = await History.open({});
    assert.deepEqual((await restarted.load(9)).turns,[{role:'user',content:'问题'},
      {role:'assistant',content:'新答案',versions:['旧答案','新答案','第三个答案'],selected:1}]);
    assert.deepEqual((await restarted.load(9)).steps,['原始审计']);
    assert.equal(db.prepare('SELECT count(*) AS n FROM entries WHERE task=9 AND role=\'user\'').get().n,1);
    await restarted.clearTasks();
    assert.equal(db.prepare('SELECT count(*) AS n FROM reply_versions').get().n,0);
    assert.deepEqual((await restarted.load(9)).turns,[]);
  } finally { db.close(); }
});

test('stale scope, stale expected, wrong index, empty answer and storage failure preserve selected answer', async () => {
  const db = new DatabaseSync(':memory:');
  try {
    const mock = platform(db);
    const history = await mock.History.open({});
    await submit(history,1,'原问题','原答案');
    await submit(history,2,'其他问题','其他答案','other');
    const snapshot = await history.load(1);
    await assert.rejects(history.regenerate(1,'wrong',1,'原答案','改写'));
    await assert.rejects(history.regenerate(1,'folder',0,'原答案','改写'));
    await assert.rejects(history.regenerate(1,'folder',1,'过期','改写'));
    await assert.rejects(history.regenerate(1,'folder',1,'原答案','   '));
    await assert.rejects(history.selectVersion(1,'folder',1,1));
    await assert.rejects(history.selectVersion(1,'wrong',1,0));
    mock.failUpdate(true);
    await assert.rejects(history.regenerate(1,'folder',1,'原答案','改写'));
    mock.failUpdate(false);
    assert.deepEqual(await history.load(1),snapshot);
    assert.equal(db.prepare('SELECT count(*) AS n FROM reply_versions').get().n,0);
    assert.equal((await history.load(2)).turns[1].content,'其他答案');
    await history.regenerate(1,'folder',1,'原答案','第二答案');
    const versions = await history.load(1);
    mock.failUpdate(true);
    await assert.rejects(history.selectVersion(1,'folder',1,0));
    mock.failUpdate(false);
    assert.deepEqual(await history.load(1),versions);
    await history.begin(1,'新问题','folder',true);
    await assert.rejects(history.regenerate(1,'folder',1,'第二答案','旧轮改写'));
    await history.abortPrepared(1,'错误');
    await assert.rejects(history.selectVersion(1,'folder',1,0));
    assert.equal((await history.load(1)).turns[1].content,'第二答案');
  } finally { db.close(); }
});

test('regeneration keeps prior selected history and original user only; actual Agent excludes variants', async () => {
  const input = [
    {role:'notice',content:'旧提示'}, {role:'user',content:'第一问'},
    {role:'assistant',content:'已选答案',versions:['隐藏答案','已选答案'],selected:1},
    {role:'user',content:'当前问'}, {role:'assistant',content:'待重生成答案',versions:['未选','待重生成答案'],selected:1}
  ];
  assert.equal(canRegenerate(input,4),true);
  assert.equal(canRegenerate(input,2),false);
  assert.equal(canRegenerate([...input,{role:'notice',content:'中断'}],4),false);
  assert.equal(canRegenerate([{role:'assistant',content:'无问题'}],0),false);
  const history = regenerationHistory(input,4);
  assert.deepEqual(history,[{role:'user',content:'第一问'},{role:'assistant',content:'已选答案'},{role:'user',content:'当前问'}]);
  let request;
  const transport = {async stream(body, consume) {
    request = JSON.parse(body);
    consume('data: {"choices":[{"index":0,"delta":{"content":"新答"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n');
  }};
  assert.equal(await new Agent(transport,[]).run('test',history,new CancelToken(),()=>{},async()=>false),'新答');
  assert.deepEqual(request.messages.slice(1),history);
  assert.equal(JSON.stringify(request).includes('未选'),false);
  assert.equal(JSON.stringify(request).includes('待重生成答案'),false);
});
