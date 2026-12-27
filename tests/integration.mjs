import test from 'node:test'
import assert from 'node:assert/strict'
import { registerHooks, stripTypeScriptTypes } from 'node:module'
import { readFile } from 'node:fs/promises'
import { Agent, CancelToken, inspectProbe } from '../entry/src/main/ets/core/Agent.ts'
import { OfflineExample } from '../entry/src/main/ets/platform/Offline.ts'

registerHooks({ resolve(name, context, next) {
  return next(name === './Safety' ? './Safety.ts' : name, context)
} })
const office = await import('../entry/src/main/ets/files/Office.ts')

for (const approve of [false, true]) {
  test('offline example with real Agent and XLSX writer, approval=' + approve, async () => {
    let written, confirmation
    const tool = { name: 'create_xlsx', risk: 'write', description: 'test', parameters: '{"type":"object"}',
      async run(input) {
        assert.equal(input, confirmation)
        const {path, rows, sheetName} = JSON.parse(input)
        written = office.makeXlsx(sheetName, rows)
        return '已保存 ' + path
      }
    }
    const result = await new Agent(new OfflineExample(), [tool]).run('', [{role:'user',content:'离线示例'}],
      new CancelToken(), () => {}, async (name, input) => {
        assert.equal(name, 'create_xlsx')
        assert.equal(JSON.parse(input).path, '周计划示例.xlsx')
        confirmation = input
        return approve
      })
    assert.ok(confirmation)
    if (!approve) {
      assert.equal(written, undefined)
      assert.match(result, /已取消/)
    } else {
      assert.match(result, /已在工作区创建/)
      const xml = new TextDecoder().decode(office.readStoredOffice(written, 'xl/worksheets/sheet1.xml'))
      assert.match(office.extractOfficeText(xml, false), /A4: 交付复盘/)
    }
  })
}

// Exercise the actual network adapter with a narrow fake of the platform callback API.
const ets = await readFile(new URL('../entry/src/main/ets/network/Network.ets', import.meta.url), 'utf8')
const code = stripTypeScriptTypes(ets.slice(ets.indexOf('function hostname(')).replace(/export /g, ''))
function adapter(handler, host = '8.8.8.8', onCancel = () => {}) {
  const rcp = {
    Request: class {
      constructor(url, method, headers, body) { Object.assign(this, {url, method, headers, body}) }
    },
    createSession({requestConfiguration: config}) {
      return {fetch(req) {return handler(req, config)}, cancel: onCancel, close() {}}
    }
  }
  const util = { TextDecoder: {create() {
    const decoder = new TextDecoder()
    return {decodeToString: (array, opts) => decoder.decode(array, opts)}
  }} }
  const dns = {getAddressesByName: typeof host === 'function' ? host : async () => [{address:host}]}
  return Function('rcp','util','connection','inspectProbe',
    code + '\nreturn {ModelTransport,webTools,listModels,probeModel}')(rcp,util,dns,inspectProbe)
}
test('RCP byte boundary, SSE and auth stay scoped to the configured endpoint', async () => {
  const requests = []
  const {ModelTransport, webTools} = adapter(async (req, config) => {
    requests.push(req)
    assert.equal(config.transfer.autoRedirect, false)
    assert.equal(config.dns.dnsRules[0].ipAddresses[0], '8.8.8.8')
    const events = config.tracing.httpEventsHandler
    events.onStatusCodeReceive(200)
    const data = req.method === 'POST' ?
      'data: {"choices":[{"index":0,"delta":{"content":"已完成🌿"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n' : '示例页面'
    for (const byte of new TextEncoder().encode(data)) events.onDataReceive(new Uint8Array([byte]).buffer)
    return {statusCode:200}
  })
  const agent = new Agent(new ModelTransport('https://model.example.org/v1', 'test-only'), [])
  assert.equal(await agent.run('demo', [], new CancelToken(), () => {}, async () => false), '已完成🌿')
  assert.equal(requests[0].headers.Authorization, 'Bearer test-only')
  assert.equal(requests[0].url, 'https://model.example.org/v1/chat/completions')
  const tools = webTools('https://search.example.org/query?q={q}')
  assert.equal(await tools[1].run('{"query":"a & b"}', new CancelToken()), '示例页面')
  assert.equal(requests[1].url, 'https://search.example.org/query?q=a%20%26%20b')
  assert.equal(requests[1].headers.Authorization, undefined)
  assert.throws(() => new ModelTransport('http://127.0.0.1:9000/v1', 'test-only'))
})
test('private DNS binding and redirects fail closed without fetching another origin', async () => {
  let hits = 0
  const handler = async () => { hits++; return {statusCode:302} }
  const args = '{"url":"https://public.example.org/"}'
  await assert.rejects(adapter(handler, '10.2.3.4').webTools('')[0].run(args, new CancelToken()))
  assert.equal(hits, 0)
  await assert.rejects(adapter(handler).webTools('')[0].run(args, new CancelToken()))
  assert.equal(hits, 1)
})

function respond(config, body, status = 200) {
  const events = config.tracing.httpEventsHandler
  events.onStatusCodeReceive(status)
  events.onDataReceive(new TextEncoder().encode(body).buffer)
  return { statusCode: status }
}

const answer = 'data: {"choices":[{"index":0,"delta":{"content":"OK"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n'
function toolAnswer(name, args, reason = 'tool_calls') {
  const pieces = [
    { delta: { tool_calls: [{ index: 0, id: 'probe', type: 'function', function: { name, arguments: args.slice(0, 6) } }] } },
    { delta: { tool_calls: [{ index: 0, function: { arguments: args.slice(6) } }] }, finish_reason: reason }
  ]
  return pieces.map(piece => 'data: ' + JSON.stringify({ choices: [{ index: 0, ...piece }] }) + '\r\n\r\n').join('') +
    'data: [DONE]\r\n\r\n'
}

test('model listing uses the bound GET URL and handles standard and local schemas', async () => {
  const requests = []
  const {listModels} = adapter(async (request, config) => {
    requests.push(request)
    assert.equal(config.transfer.autoRedirect, false)
    assert.equal(config.proxy, 'no-proxy')
    const body = request.url.startsWith('http://') ?
      { models: [{ name: 'qwen:latest' }, { model: 'llama:8b' }, 'manual'] } :
      { data: [{ id: '中文模型' }, { id: '中文模型' }, { id: 'secret-example' }, { id: 'unsafe\nmodel' }, null, {}] }
    return respond(config, JSON.stringify(body))
  })
  const cancel = new CancelToken()
  assert.deepEqual(await listModels('https://model.example.org/custom/v1/', 'secret-example', cancel), ['中文模型'])
  assert.deepEqual(await listModels('http://127.0.0.1:11434/v1', '', cancel), ['qwen:latest', 'llama:8b', 'manual'])
  await assert.rejects(listModels('http://127.0.0.1:11434/v1', 'secret-example', cancel), /不允许使用 API 密钥/)
  assert.deepEqual(requests.map(({ url, method, headers, body }) => [url, method, headers.Authorization, body]), [
    ['https://model.example.org/custom/v1/models', 'GET', 'Bearer secret-example', undefined],
    ['http://127.0.0.1:11434/v1/models', 'GET', undefined, undefined]
  ])
})

test('model listing caps bytes and identifiers and never returns a raw error body', async () => {
  const base = 'https://model.example.org/v1'
  const limit = adapter(async (_, config) => respond(config,
    JSON.stringify({ data: Array.from({ length: 650 }, (_, index) => ({ id: 'model-' + index })) })))
  assert.equal((await limit.listModels(base, '', new CancelToken())).length, 500)
  const oversize = adapter(async (_, config) => respond(config, 'x'.repeat(512 * 1024 + 1)))
  await assert.rejects(oversize.listModels(base, '', new CancelToken()), /手动填写/)
  const invalid = adapter(async (_, config) => respond(config, '{secret-example'))
  await assert.rejects(invalid.listModels(base, '', new CancelToken()), /格式无效/)
  for (const [status, error] of [[302, /重定向/], [401, /密钥和权限/], [429, /额度不足/]]) {
    let requests = 0
    const api = adapter(async (_, config) => { requests++; return respond(config, 'secret-example', status) })
    await assert.rejects(api.listModels(base, 'secret-example', new CancelToken()), error)
    assert.equal(requests, 1)
  }
})

test('probe detects a real complete function call and never executes or sends a tool result', async () => {
  const requests = []
  const api = adapter(async (req, config) => {
    requests.push(req)
    return respond(config, toolAnswer('hagent_probe', '{"value":"ok"}'))
  })
  const message = await api.probeModel('https://model.example.org/v1', 'test-key', 'demo', new CancelToken(), true)
  assert.match(message, /已验证模型工具调用/)
  assert.equal(requests.length, 1)
  const [request] = requests
  const body = JSON.parse(request.body)
  assert.equal(request.url, 'https://model.example.org/v1/chat/completions')
  assert.equal(request.headers.Authorization, 'Bearer test-key')
  assert.equal(body.stream, true)
  assert.equal(body.model, 'demo')
  assert.ok(body.max_tokens <= 64)
  assert.deepEqual(body.tools.map(tool => tool.function.name), ['hagent_probe'])
  assert.deepEqual(body.messages.map(message => message.role), ['user'])
  for (const payload of [
    toolAnswer('add_todos', '{"value":"ok"}'),
    toolAnswer('hagent_probe', '{"value":"bad"}'),
    toolAnswer('hagent_probe', '{"value":"ok"}', 'length')
  ]) {
    const bad = adapter(async (_, config) => respond(config, payload))
    assert.match(await bad.probeModel('https://model.example.org/v1', '', 'demo', new CancelToken(), true), /未通过验证/)
  }
  const broken = adapter(async (_, config) => respond(config, answer.slice(0, -1)))
  await assert.rejects(broken.probeModel('https://model.example.org/v1', '', 'demo', new CancelToken(), false), /流式回复/)
})

test('probe distinguishes text replies from rejected tool requests and cancels DNS or active requests', async () => {
  const base = 'https://model.example.org/v1'
  const text = adapter(async (_, config) => respond(config, answer))
  assert.match(await text.probeModel(base, '', 'demo', new CancelToken(), true), /仅收到文本/)
  assert.match(await text.probeModel(base, '', 'demo', new CancelToken(), false), /已验证文本/)
  const attempts = []
  const fallback = adapter(async (request, config) => {
    const body = JSON.parse(request.body)
    attempts.push(body)
    return body.tools ? respond(config, 'secret-example', 400) : respond(config, answer)
  })
  assert.match(await fallback.probeModel(base, 'secret-example', 'demo', new CancelToken(), true), /仅验证了文本/)
  assert.equal(attempts.length, 2)
  assert.equal(attempts[1].tools, undefined)

  const token = new CancelToken()
  const dnsLookup = Promise.withResolvers()
  const dns = adapter(async () => assert.fail('cancelled DNS must not open a request'), () => dnsLookup.promise)
  const awaitingDns = dns.listModels(base, '', token)
  token.cancel()
  await assert.rejects(awaitingDns, /已取消/)
  dnsLookup.resolve([{ address: '8.8.8.8' }])

  const started = Promise.withResolvers()
  const transfer = Promise.withResolvers()
  const token2 = new CancelToken()
  const inflight = adapter(async () => { started.resolve(); return transfer.promise }, '8.8.8.8',
    () => transfer.reject(new Error('secret-example')))
  const awaitingTransfer = inflight.probeModel(base, 'secret-example', 'demo', token2, true)
  await started.promise
  token2.cancel()
  await assert.rejects(awaitingTransfer, /已取消/)
})
