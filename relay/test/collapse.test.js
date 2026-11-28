// One alert per Registro item (relay 1.1.0): replaced in place by its collapse
// id, taken away by a withdraw; and every envelope from before still carried
// as it was.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { earn, makeRelay, vectors } from './helpers.js';
import { leaksIn } from '../lib/log.js';

const find = (name) => vectors.requests.find((r) => r.name === name).request;

async function harness() {
  const h = makeRelay();
  const cap = (await earn(h)).cap;
  h.apns.sent.length = 0;
  return { h, cap };
}

test('an alert with a collapse id sets apns-collapse-id, and the payload is the alert it always was', async () => {
  const { h, cap } = await harness();
  const request = find('alert-collapse');
  assert.match(request.collapseId, /^r[0-9a-f]{32}$/, 'the Core writes an opaque id');
  const sent = await h.post('/v1/push', { ...request, cap });
  assert.equal(sent.status, 200, JSON.stringify(sent.body));
  const { headers, payload } = h.apns.sent.at(-1);
  assert.equal(headers['apns-collapse-id'], request.collapseId);
  assert.equal(headers['apns-push-type'], 'alert');
  assert.equal(payload.aps['mutable-content'], 1);
  assert.equal(payload.lb.e, request.envelope);
  assert.equal(payload.lb.w, undefined, 'an alert takes nothing away');
});

test("an old source's alert, without a collapse id, gets no collapse header", async () => {
  const { h, cap } = await harness();
  for (const name of ['alert-permission', 'alert-turn-done']) {
    const request = find(name);
    assert.equal(request.collapseId, undefined, `${name} is the wire of before`);
    assert.equal((await h.post('/v1/push', { ...request, cap })).status, 200);
    assert.equal(h.apns.sent.at(-1).headers['apns-collapse-id'], undefined);
  }
  const background = await h.post('/v1/push', { ...find('background-counts'), cap });
  assert.equal(background.status, 200);
  assert.deepEqual(h.apns.sent.at(-1).payload.aps, { 'content-available': 1 });
  assert.equal(h.apns.sent.at(-1).payload.lb.w, undefined);
});

test('a withdraw is a silent push with the envelope and the id to take away, never an alert', async () => {
  const { h, cap } = await harness();
  const request = find('withdraw');
  assert.equal(request.kind, 'withdraw');
  assert.equal(request.collapseId, find('alert-collapse').collapseId, 'the same item, the same id');
  const sent = await h.post('/v1/push', { ...request, cap });
  assert.equal(sent.status, 200, JSON.stringify(sent.body));
  const { headers, payload } = h.apns.sent.at(-1);
  assert.equal(headers['apns-push-type'], 'background');
  assert.equal(headers['apns-priority'], '5');
  assert.equal(headers['apns-topic'], 'com.lampboard.ios');
  assert.equal(headers['apns-collapse-id'], undefined, 'a background push replaces nothing');
  assert.deepEqual(payload.aps, { 'content-available': 1 }, 'no alert, no sound, no badge');
  assert.deepEqual(payload.lb, { e: request.envelope, w: request.collapseId });
});

test('a withdraw needs its collapse id and priority 5', async () => {
  const { h, cap } = await harness();
  const { collapseId: _id, ...bare } = find('withdraw');
  assert.equal((await h.post('/v1/push', { ...bare, cap })).status, 400);
  assert.equal((await h.post('/v1/push', { ...find('withdraw'), cap, priority: 10 })).status, 400);
  assert.equal((await h.post('/v1/push', { ...find('withdraw'), cap, envelope: undefined })).status, 400, 'an envelope, always');
  assert.equal(h.apns.sent.length, 0);
});

const invalid = [
  ['empty', ''],
  ['65 characters', 'r'.repeat(65)],
  ['a space', 'item 7'],
  ['a line break', 'r1\r\napns-priority: 10'],
  ['a slash', 'project/alpha'],
  ['a letter outside ASCII', 'città'],
  ['a number', 42],
  ['an object', { id: 'r1' }],
];
for (const [what, value] of invalid) {
  test(`a collapse id with ${what} is refused and nothing reaches APNs`, async () => {
    const { h, cap } = await harness();
    for (const name of ['alert-collapse', 'withdraw']) {
      const sent = await h.post('/v1/push', { ...find(name), cap, collapseId: value });
      assert.equal(sent.status, 400, `${name}: ${JSON.stringify(sent.body)}`);
      assert.equal(sent.body.outcome, 'refused');
    }
    assert.equal(h.apns.sent.length, 0);
  });
}

test('64 characters of the allowed shapes are taken', async () => {
  const { h, cap } = await harness();
  const id = 'a.b_c:d-'.repeat(8);
  assert.equal(id.length, 64);
  assert.equal((await h.post('/v1/push', { ...find('alert-collapse'), cap, collapseId: id })).status, 200);
  assert.equal(h.apns.sent.at(-1).headers['apns-collapse-id'], id);
});

test('counts and Live Activities take no collapse id', async () => {
  const { h, cap } = await harness();
  const id = find('alert-collapse').collapseId;
  assert.equal((await h.post('/v1/push', { ...find('background-counts'), cap, collapseId: id })).status, 400);
  const device = await earn(h);
  const live = await h.post('/v1/capability/liveactivity', {
    cap: device.cap, token: device.token, environment: 'sandbox', liveActivityToken: find('liveactivity-counts').token,
  });
  h.apns.sent.length = 0;
  assert.equal((await h.post('/v1/push', { ...find('liveactivity-counts'), cap: live.body.cap, collapseId: id })).status, 400);
  assert.equal(h.apns.sent.length, 0);
});

test('a withdraw needs the device capability, not a Live Activity one', async () => {
  const { h } = await harness();
  const device = await earn(h);
  const live = await h.post('/v1/capability/liveactivity', {
    cap: device.cap, token: device.token, environment: 'sandbox', liveActivityToken: find('liveactivity-counts').token,
  });
  const sent = await h.post('/v1/push', { ...find('withdraw'), token: find('liveactivity-counts').token, cap: live.body.cap });
  assert.equal(sent.status, 403);
});

test('withdraws have their own hourly quota', async () => {
  const { h, cap } = await harness();
  let last;
  for (let i = 0; i < 61; i += 1) last = await h.post('/v1/push', { ...find('withdraw'), cap });
  assert.equal(last.status, 429);
  assert.equal(last.body.outcome, 'quota');
  assert.equal((await h.post('/v1/push', { ...find('alert-collapse'), cap })).status, 200, 'the alerts are not spent');
});

test("APNs's id comes back to the source and into the log, the collapse id into neither", async () => {
  const { h, cap } = await harness();
  const apnsId = '0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0';
  h.apns.answer = () => ({ status: 200, apnsId });
  const request = find('alert-collapse');
  const sent = await h.post('/v1/push', { ...request, cap });
  assert.deepEqual(sent.body, { outcome: 'ok', apnsId });
  const line = JSON.parse(h.lines.at(-1));
  assert.equal(line.apnsId, apnsId);
  assert.equal(line.collapse, true);
  assert.equal(line.kind, 'alert');
  await h.post('/v1/push', { ...find('withdraw'), cap });
  assert.equal(JSON.parse(h.lines.at(-1)).kind, 'withdraw');
  assert.deepEqual(leaksIn(h.lines.join('\n'), [request.collapseId, request.envelope, request.token, cap]), []);
  h.apns.answer = () => ({ status: 200, apnsId: 'not-a-uuid\nforged' });
  assert.deepEqual((await h.post('/v1/push', { ...request, cap })).body, { outcome: 'ok' }, 'only a UUID is passed on');
});

test('the health says the version that takes collapse ids, and the withdraw quota', async () => {
  const h = makeRelay();
  const health = await h.get('/health');
  assert.equal(health.body.version, '1.1.0');
  assert.equal(health.body.limits.withdraw, 60);
});
