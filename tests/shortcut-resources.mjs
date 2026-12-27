import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { parse } from 'node:path';
import test from 'node:test';

const root = new URL('../', import.meta.url);
const entry = new URL('entry/src/main/', root);
const resources = new URL('resources/base/', entry);
const read = (path, base) => readFileSync(new URL(path, base), 'utf8');
const readJson = (path, base) => JSON.parse(read(path, base));
const { shortcuts } = readJson('profile/shortcuts.json', resources);
const actions = new Map([
  ['todos', '我的待办'],
  ['ocr', '图片提字'],
  ['new', '新建对话']
]);

test('launcher shortcut labels resolve to the intended Chinese names', () => {
  const entries = readJson('element/string.json', resources).string;
  const icons = new Set(readdirSync(new URL('media/', resources)).map(file => parse(file).name));
  assert.deepEqual(shortcuts.map(shortcut => shortcut.shortcutId),
    Array.from(actions.keys(), action => 'hagent_' + action));

  for (const [index, [action, label]] of Array.from(actions.entries()).entries()) {
    const shortcut = shortcuts[index];
    const key = /^\$string:([a-z0-9_]+)$/.exec(shortcut.label)?.[1];
    assert.ok(key, shortcut.shortcutId + ' must use a string resource');
    assert.deepEqual(entries.filter(resource => resource.name === key).map(resource => resource.value), [label]);
    assert.equal(shortcut.icon, '$media:shortcut_' + action);
    assert.ok(icons.has('shortcut_' + action));
  }
});

test('launcher shortcut wants target the registered ability and dispatch the original actions', async () => {
  const { app } = readJson('AppScope/app.json5', root);
  // This manifest uses JSON with trailing commas.
  const { module } = JSON.parse(read('module.json5', entry).replace(/,(?=\s*[}\]])/g, ''));
  const ability = module.abilities.find(item => item.name === module.mainElement);
  assert.ok(ability?.metadata.some(item =>
    item.name === 'ohos.ability.shortcuts' && item.resource === '$profile:shortcuts'));

  const source = stripTypeScriptTypes(read('ets/platform/PhoneInput.ets', entry));
  const { readShortcut } = await import('data:text/javascript,' + encodeURIComponent(source));
  for (const [index, action] of Array.from(actions.keys()).entries()) {
    assert.deepEqual(shortcuts[index].wants, [{
      bundleName: app.bundleName,
      moduleName: module.name,
      abilityName: ability.name,
      parameters: { 'hagent.shortcut': action }
    }]);
    assert.deepEqual(readShortcut(shortcuts[index].wants[0].parameters['hagent.shortcut']), { kind: action, text: '' });
  }
});
