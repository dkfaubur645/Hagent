import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import { PROVIDERS, providerIndex, modelIndex, pickProvider, pickModel } from '../entry/src/main/ets/network/Presets.ts';
import { CancelToken } from '../entry/src/main/ets/core/Agent.ts';

const source = await readFile(new URL('../entry/src/main/ets/network/Network.ets', import.meta.url), 'utf8');
const code = stripTypeScriptTypes(source.slice(source.indexOf('function hostname(')).replace(/export /g, ''));
const received = [];
const rcp = {
  Request: class { constructor(url, method, headers, body) { Object.assign(this, {url, method, headers, body}); } },
  createSession: () => ({ async fetch(request) { received.push(request); return {statusCode:200}; }, cancel() {}, close() {} })
};
const util = { TextDecoder: { create() { const decoder = new TextDecoder(); return {decodeToString: (array, options) => decoder.decode(array, options)}; } } };
const connection = { getAddressesByName: async () => [{address:'8.8.8.8'}] };
const { validateEndpoint, ModelTransport, compatibleModelBody } = Function('rcp','util','connection', code + '\nreturn {validateEndpoint,ModelTransport,compatibleModelBody}')(rcp, util, connection);

const custom = PROVIDERS.length - 1;
test('every published preset uses the actual network endpoint validator and discoverable model IDs', () => {
  for (const [index, preset] of PROVIDERS.entries()) {
    if (index === custom) { assert.equal(preset.models.length, 0); continue; }
    assert.doesNotThrow(() => validateEndpoint(preset.address));
    assert.equal(providerIndex(preset.address + '/'), index);
    assert.equal(new Set(preset.models).size, preset.models.length);
    for (const [modelIndexValue, model] of preset.models.entries()) assert.equal(modelIndex(index, model), modelIndexValue);
  }
  assert.equal(providerIndex('https://api.deepseek.com/v1'), 0);
  for (const address of ['https://api.deepseek.com.evil.com','https://api.deepseek.com/custom','https://model.invalid/v1','']) assert.equal(providerIndex(address), custom);
});

test('switch selects provider default, but same provider and custom preserve editable values', () => {
  const draft = {address:'https://custom.example.com/api/v1',model:'custom-model'};
  assert.deepEqual(pickProvider(custom,draft.address,draft.model),draft);
  assert.deepEqual(pickProvider(0,draft.address,draft.model), {address:PROVIDERS[0].address,model:PROVIDERS[0].models[0]});
  const known = {address:'https://api.deepseek.com/v1',model:'manual-id'};
  assert.deepEqual(pickProvider(0,known.address,known.model),known);
  assert.equal(modelIndex(0, known.model),PROVIDERS[0].models.length);
  assert.deepEqual(pickModel(0,PROVIDERS[0].models.length,known.address,known.model),known);
  assert.deepEqual(pickModel(0,1,known.address,known.model),{address:known.address,model:'deepseek-v4-pro'});
});

test('request adaptation is restricted to the exact provider and model, preserving all agent fields', async () => {
  const original = {model:'deepseek-flash',messages:[{role:'user',content:'你好'}],stream:true,tools:[{type:'function'}]};
  const body = JSON.stringify(original);
  await new ModelTransport('https://api.deepseek.com', 'fake').stream(body,()=>{},new CancelToken());
  assert.deepEqual(JSON.parse(received.at(-1).body),{...original,thinking:{type:'disabled'}});
  assert.deepEqual(JSON.parse(compatibleModelBody('https://api.deepseek.com/v1/chat/completions',body)),{...original,thinking:{type:'disabled'}});
  for (const address of ['https://api.deepseek.com/custom','https://api.deepseek.com.evil.com/v1','https://api.deepseek.com:8443/v1','https://openrouter.ai/api/v1']) {
    await new ModelTransport(address,'fake').stream(body,()=>{},new CancelToken());
    assert.equal(received.at(-1).body,body,address);
  }
  const unknown = JSON.stringify({...original,model:'future-model'});
  assert.equal(compatibleModelBody('https://api.deepseek.com/chat/completions',unknown),unknown);
  for (const provider of PROVIDERS.slice(1,3)) {
    for (const model of provider.models) {
      const input = {...original,model};
      await new ModelTransport(provider.address,'fake').stream(JSON.stringify(input),()=>{},new CancelToken());
      assert.deepEqual(JSON.parse(received.at(-1).body),{...input,enable_thinking:false});
    }
  }
  const directKimi = JSON.stringify({...original,model:'kimi-k3'});
  assert.equal(compatibleModelBody('https://api.moonshot.cn/v1/chat/completions',directKimi),directKimi);
});
