import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';

// Pure URL policy functions are executed from the actual ETS source on the host.
const source = await readFile(new URL('../entry/src/main/ets/network/Network.ets', import.meta.url), 'utf8');
const prefix = source.slice(source.indexOf('function hostname('), source.indexOf('async function pinnedDns'));
const policy = await import('data:text/javascript,' + encodeURIComponent(stripTypeScriptTypes(prefix + '\nexport { publicIPv4 };')));

test('model endpoint validation accepts explicit local HTTP and public HTTPS custom prefix', () => {
  for (const url of ['http://127.0.0.1:11434/v1','http://192.168.1.2:8000/v1','http://172.31.8.1:9000/v1','https://example.com:8443/api/v3']) {
    assert.doesNotThrow(() => policy.validateEndpoint(url));
  }
  for (const url of ['http://example.com/v1','http://127.0.0.1/v1','http://127.0.0.1:80/api','http://127.000.0.1:80/v1','https://example.com@evil.com/v1','https://example.com:99999/v1','https://example.com/v1?token=x']) {
    assert.throws(() => policy.validateEndpoint(url), url);
  }
});

test('search template permits exactly one query value substitution and disallows credentials', () => {
  for (const url of ['', 'https://example.com/search?q={q}']) assert.doesNotThrow(() => policy.validateSearchTemplate(url));
  for (const url of ['http://example.com/?q={q}','https://user:secret@example.com/?q={q}','https://example.com/{q}','https://example.com/?{q}=x','https://example.com/?q={q}&password=a','https://example.com/?q={q}&q2={q}','https://127.0.0.1/?q={q}']) {
    assert.throws(() => policy.validateSearchTemplate(url), url);
  }
});

test('DNS pin policy rejects local, link-local, CGNAT and malformed addresses', () => {
  for (const ip of ['127.0.0.1','10.1.2.3','192.168.0.1','172.16.0.1','169.254.169.254','100.64.0.1','192.0.2.1','224.1.1.1','8.8.08.8','::ffff:127.0.0.1']) assert.equal(policy.publicIPv4(ip), false, ip);
  for (const ip of ['8.8.8.8','1.1.1.1','23.45.67.89']) assert.equal(policy.publicIPv4(ip), true, ip);
});
