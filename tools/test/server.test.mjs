// End-to-end checks of the Kotlin server. Run: node --test tools/test/server.test.mjs
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { mkdtempSync, readFileSync, writeFileSync, existsSync, readdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import net from 'node:net';

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const java = 'C:/Program Files/Android/Android Studio/jbr/bin/java.exe';
const work = mkdtempSync(join(tmpdir(), 'drop-'));
const UNIT = 256 * 1024, CHUNK = 4 * 1024 * 1024, PER = CHUNK / UNIT;
const children = new Set();

async function launch(folder, shared = [], connect = true) {
  const p = spawn(java, ['-cp', join(root, 'build/laptop/drop.jar'), 'dev.hotspotdrop.laptop.LaptopKt',
    join(root, 'android/app/src/main/assets/index.html'), folder, 'tok', '0', ...shared]);
  children.add(p);
  let wrong = '';
  p.stderr.on('data', d => wrong += d);
  const port = await new Promise((ok, no) => {
    let s = '';
    p.stdout.on('data', d => { s += d; const m = /PORT (\d+)/.exec(s); if (m) ok(+m[1]); });
    p.on('exit', () => no(new Error('server exited: ' + s)));
  });
  let said = '';
  p.stdout.on('data', d => said += d);
  const s = { port, said: () => said, errors: () => wrong, base: `http://127.0.0.1:${port}/tok/`, cookie: '', type: line => p.stdin.write(line + '\n'), kill: () => new Promise(r => { p.once('exit', r); p.kill(); children.delete(p); }) };
  if (connect) await join2(s);
  return s;
}
/* The number is only on the phone's screen. Here that is what the server prints. */
async function number(s, seen = 0) {
  for (let i = 0; i < 60; i++) {
    const all = [...s.said().matchAll(/ASKING (\d{4})/g)];
    if (all.length > seen) return all.at(-1)[1];
    await new Promise(r => setTimeout(r, 40));
  }
  throw new Error('no number shown');
}
const asked = s => [...s.said().matchAll(/ASKING/g)].length;
const enter = (s, code) => call(s, 'enter', { method: 'POST', body: new URLSearchParams({ code }) });
/* This device asks, and the person types the number from the phone, or the phone declines. */
async function join2(s, answer = 'type') {
  const seen = asked(s), r = await fetch(s.base + 'ask', { method: 'POST', headers: { 'user-agent': 'iPhone' } });
  s.cookie = r.headers.get('set-cookie').split(';')[0];
  const code = await number(s, seen);
  if (answer === 'type') assert.equal((await enter(s, code)).status, 200);
  else s.type('decline ' + code);
  for (let i = 0; i < 50; i++) {
    const now = await state(s);
    if (now !== 'waiting') return now;
    await new Promise(r => setTimeout(r, 40));
  }
  throw new Error('no answer');
}
const call = (s, path, o = {}) => fetch(path.startsWith('http') ? path : s.base + path, { ...o, headers: { ...o.headers, cookie: s.cookie } });
const state = async s => { const r = await call(s, 'session'); return r.ok ? (await r.json()).state : r.status; };
after(() => { for (const p of children) p.kill(); setTimeout(() => rmSync(work, { recursive: true, force: true }), 500); });

const start = async (s, data, name, key = 'k') => {
  const r = await call(s, 'start', { method: 'POST', body: new URLSearchParams({ key, name, size: data.length, type: '' }) });
  return { status: r.status, ...(await r.json()) };
};
/* Pieces of 4 MB, each made of 16 units. */
const put = (s, id, i, data, headers = {}) => call(s, `chunk/${id}/${i * PER}`, { method: 'PUT', body: data.subarray(i * CHUNK, (i + 1) * CHUNK), headers });
const units = n => Math.ceil(n / UNIT);
const pieces = missing => missing.flatMap(([at, n]) => Array.from({ length: Math.ceil(n / PER) }, (_, k) => at / PER + k));
const hash = b => createHash('sha256').update(b).digest('hex');

test('nothing works until both sides agree, and the link is used up', async () => {
  const file = join(work, 'private.txt');
  writeFileSync(file, 'private');
  const s = await launch(join(work, 'g'), [file], false);
  const refused = async (who, code) => {
    for (const [path, method] of [['files', 'GET'], ['file/s0', 'GET'], ['start', 'POST'], ['chunk/x/0', 'PUT'], ['end', 'POST'], ['seen', 'POST'], ['leave', 'POST']])
      assert.equal((await call(who, path, { method, body: method === 'PUT' ? 'x' : undefined })).status, code, path);
  };
  assert.equal((await fetch(s.base)).status, 200, 'the page itself loads');
  await refused(s, 401);
  assert.equal(await state(s), 'new');

  const r = await fetch(s.base + 'ask', { method: 'POST' }), answer = await r.text(), code = await number(s);
  assert.match(r.headers.get('set-cookie'), /^drop=\w{32}; Path=\/tok\/; HttpOnly; SameSite=Strict$/);
  assert.equal(answer.includes(code), false, 'the number is never sent');
  s.cookie = r.headers.get('set-cookie').split(';')[0];
  assert.equal(await state(s), 'waiting');
  await refused(s, 401);
  const other = { ...s, cookie: '' };
  const second = await fetch(s.base + 'ask', { method: 'POST' });
  assert.equal(second.status, 409, 'only one device can ask at a time');
  assert.equal((await (await call(s, 'session')).text()).includes(code), false, 'nor when the page is loaded again');
  assert.equal((await enter(other, code)).status, 401, 'the number is worth nothing to another browser');
  assert.equal(await state(s), 'waiting');
  assert.equal((await enter(s, code)).status, 200);
  assert.equal(await (await call(s, 'file/s0')).text(), 'private');
  await refused(other, 403);
  await refused({ ...s, cookie: 'drop=guess' }, 403);
  assert.equal((await fetch(s.base + 'ask', { method: 'POST' })).status, 403, 'the link cannot be used again');

  assert.equal((await call(s, 'leave', { method: 'POST' })).status, 200);
  await new Promise(r => setTimeout(r, 200));   // Every open connection is closed too.
  await refused(s, 403);
  s.type('invite next');
  await new Promise(r => setTimeout(r, 200));
  s.base = s.base.replace('tok', 'next');
  assert.equal(await state(s), 'new', 'the old cookie means nothing to a new link');
  assert.equal(await join2(s, 'decline'), 403);
  await refused(s, 403);
});

test('three wrong numbers end the request', async () => {
  const s = await launch(join(work, 'n'), [], false);
  const r = await fetch(s.base + 'ask', { method: 'POST' });
  s.cookie = r.headers.get('set-cookie').split(';')[0];
  const code = await number(s), wrong = code === '0000' ? '0001' : '0000';
  for (const left of [2, 1]) {
    const no = await enter(s, wrong);
    assert.equal(no.status, 422);
    assert.equal((await no.json()).left, left);
    assert.equal((await call(s, 'files')).status, 401);
  }
  assert.equal((await enter(s, wrong)).status, 403);
  assert.equal((await enter(s, code)).status, 403, 'the right number comes too late');
  assert.equal((await fetch(s.base + 'ask', { method: 'POST' })).status, 403, 'the link is used up');
});

test('receives a file out of order and in parallel, byte for byte', async () => {
  const folder = join(work, 'a'), s = await launch(folder), data = randomBytes(CHUNK * 5 + 12345);
  const p = await start(s, data, 'video.mov');
  assert.deepEqual(p.missing, [[0, units(data.length)]]);
  await Promise.all([5, 3, 1, 0, 4, 2].map(async i => assert.equal((await put(s, p.id, i, data)).status, 200)));
  assert.equal(hash(readFileSync(join(folder, 'video.mov'))), hash(data));
  assert.equal((await put(s, p.id, 2, data)).status, 200, 'a late retry after the file finished is harmless');
  assert.deepEqual((await start(s, data, 'video.mov')).missing, []);
  assert.deepEqual(readdirSync(join(folder, '.state')), []);
});

test('continues after the connection drops mid-piece and after the server is killed', async () => {
  const folder = join(work, 'b'), data = randomBytes(CHUNK * 4 + 7);
  let s = await launch(folder);
  const p = await start(s, data, 'big.bin');
  await put(s, p.id, 0, data);
  await put(s, p.id, 3, data);
  await new Promise(done => {
    const c = net.connect(s.port, '127.0.0.1', () => {
      c.write(`PUT /tok/chunk/${p.id}/${PER} HTTP/1.1\r\nHost: x\r\nCookie: ${s.cookie}\r\nContent-Length: ${CHUNK}\r\n\r\n`);
      c.write(data.subarray(CHUNK, CHUNK + 1000000), () => setTimeout(() => { c.destroy(); done(); }, 200));
    });
  });
  const kept = Math.floor(1000000 / UNIT), rest = [[PER + kept, 2 * PER - kept], [4 * PER, 1]];
  assert.deepEqual((await start(s, data, 'big.bin')).missing, rest, 'whole units before the cut are kept');
  assert.deepEqual(await (await call(s, `chunk/${p.id}`)).json(), { saved: 2 * CHUNK + kept * UNIT, missing: rest }, 'the page can ask what arrived');
  assert.equal((await call(s, 'chunk/nope')).status, 404);
  await s.kill();
  s = await launch(folder);
  assert.equal((await put(s, p.id, 1, data)).status, 404, 'a restarted server asks the page to start again');
  const again = await start(s, data, 'big.bin');
  assert.equal(again.id, p.id);
  assert.deepEqual(again.missing, rest);
  const part = await call(s, `chunk/${p.id}/${rest[0][0]}`, { method: 'PUT', body: data.subarray(rest[0][0] * UNIT, 2 * CHUNK), headers: { 'x-last': '1' } });
  assert.equal(part.headers.get('connection'), 'close', 'a page that met a stall gets a new connection for each piece');
  for (const i of [2, 4]) assert.equal((await put(s, p.id, i, data)).status, 200);
  assert.equal(hash(readFileSync(join(folder, 'big.bin'))), hash(data));
});

test('refuses requests without the token, bad sizes and escaping names', async () => {
  const folder = join(work, 'c'), s = await launch(folder), data = Buffer.from('hello');
  for (const path of ['', 'files', 'wrong/files', 'tok2/files'])
    assert.equal((await fetch(`http://127.0.0.1:${s.port}/${path}`)).status, 403);
  const p = await start(s, data, '../../evil.txt');
  assert.equal((await call(s, `chunk/${p.id}/0`, { method: 'PUT', body: 'too long!' })).status, 400);
  assert.equal((await put(s, p.id, 0, data)).status, 200);
  assert.equal(readFileSync(join(folder, 'evil.txt'), 'utf8'), 'hello');
  assert.ok(!existsSync(join(work, '..', 'evil.txt')));
  assert.equal((await start(s, { length: 1e12 }, 'huge')).status, 507);
  const empty = await start(s, Buffer.alloc(0), 'empty.txt', 'e');
  assert.deepEqual(empty.missing, []);
  assert.ok(existsSync(join(folder, 'empty.txt')));
  await start(s, data, 'evil.txt', 'other').then(q => put(s, q.id, 0, data));
  assert.ok(existsSync(join(folder, 'evil (1).txt')), 'same name does not overwrite');
});

test('offers files to the iPhone, with ranges for continued downloads, on IPv4 and IPv6', async () => {
  const data = randomBytes(3_000_001), file = join(work, 'Ünï "x".bin'.replace(/"/g, ''));
  writeFileSync(file, data);
  const s = await launch(join(work, 'd'), [file]);
  const { files } = await (await call(s, 'files')).json();
  assert.equal(files[0].name, 'Ünï x.bin');
  const url = s.base + 'file/' + files[0].id;
  const full = await call(s, url);
  assert.match(full.headers.get('content-disposition'), /filename\*=UTF-8''%C3%9Cn%C3%AF%20x\.bin/);
  const etag = full.headers.get('etag');
  assert.equal(hash(Buffer.from(await full.arrayBuffer())), hash(data));
  const part = await call(s, url, { headers: { range: 'bytes=1000000-', 'if-range': etag } });
  assert.equal(part.status, 206);
  assert.equal(part.headers.get('content-range'), 'bytes 1000000-3000000/3000001');
  assert.equal(hash(Buffer.from(await part.arrayBuffer())), hash(data.subarray(1000000)));
  assert.equal((await call(s, url, { headers: { range: 'bytes=0-1', 'if-range': '"old"' } })).status, 200);
  assert.equal((await call(s, url, { headers: { range: 'bytes=9000000-' } })).status, 416);
  assert.equal((await call(s, 'file/nope')).status, 404);
  assert.equal((await call(s, `http://[::1]:${s.port}/tok/files`)).status, 200);
});

test('disconnecting stops everything, and a new connection continues the file', async () => {
  const folder = join(work, 'h'), s = await launch(folder), data = randomBytes(CHUNK * 3);
  const p = await start(s, data, 'trip.mov');
  await put(s, p.id, 0, data);
  s.type('disconnect');
  await new Promise(r => setTimeout(r, 300));
  assert.equal((await put(s, p.id, 1, data)).status, 403);
  s.type('invite tok');
  await new Promise(r => setTimeout(r, 200));
  assert.equal(await join2(s), 'allowed');
  assert.deepEqual((await (await call(s, 'files')).json()).files, []);
  const again = await start(s, data, 'trip.mov');
  assert.deepEqual(again.missing, [[PER, 2 * PER]]);
  for (const i of [1, 2]) await put(s, again.id, i, data);
  assert.equal(hash(readFileSync(join(folder, 'trip.mov'))), hash(data));
});

test('a received file that was deleted can be sent again', async () => {
  const folder = join(work, 'g'), s = await launch(folder), data = randomBytes(CHUNK + 5);
  let p = await start(s, data, 'again.bin');
  for (const i of [0, 1]) await put(s, p.id, i, data);
  assert.deepEqual((await start(s, data, 'again.bin')).missing, []);
  rmSync(join(folder, 'again.bin'));
  p = await start(s, data, 'again.bin');
  assert.deepEqual(p.missing, [[0, units(data.length)]]);
  for (const i of [0, 1]) await put(s, p.id, i, data);
  assert.equal(hash(readFileSync(join(folder, 'again.bin'))), hash(data));
});

test('accepts batch totals and an end marker', async () => {
  const s = await launch(join(work, 'f')), form = o => ({ method: 'POST', body: new URLSearchParams(o) });
  assert.equal((await call(s, 'start', form({ key: 'k', name: 'a', size: 5, type: '', batch: 'b1', batchFiles: 3, batchBytes: 99 }))).status, 200);
  assert.equal((await call(s, 'end', form({ batch: 'b1' }))).status, 200);
  assert.equal((await call(s, 'files')).status, 200, 'connection stays usable');
});

/* Sends exactly these bytes, as no browser would. */
const raw = (s, text, wait = 1500) => new Promise(ok => {
  let got = '';
  const c = net.connect(s.port, '127.0.0.1', () => c.write(text));
  c.setTimeout(wait, () => c.destroy());
  c.on('data', d => { got += d; c.destroy(); });
  c.on('error', () => {}).on('close', () => ok(got));
});

test('nonsense from a stranger never ends the app', async () => {
  const s = await launch(join(work, 'nonsense'), [], false);
  const r = await fetch(s.base + 'ask', { method: 'POST' });
  s.cookie = r.headers.get('set-cookie').split(';')[0];
  const post = (path, body, length = body.length) => `POST /tok/${path} HTTP/1.1\r\nCookie: ${s.cookie}\r\nContent-Length: ${length}\r\n\r\n${body}`;
  for (const text of [
    post('enter', 'code=%zz'), post('enter', 'code=%'), post('enter', '', -5), post('enter', '', 'x'), post('ask', '', '99999999999999999999'),
    'GET / HTTP/1.1\r\n\r\n', 'GET // HTTP/1.1\r\n\r\n', '\r\n\r\n', '\0\0\0\r\n\r\n', 'GET /tok/../../etc/passwd HTTP/1.1\r\n\r\n',
    'GET /tok/file/%2e%2e%2f HTTP/1.1\r\n\r\n', `PUT /tok/chunk/x/-1 HTTP/1.1\r\nContent-Length: -1\r\n\r\n`, 'A'.repeat(20000), 'GET /tok/ HTTP/1.1\r\n' + 'a: b\r\n'.repeat(500) + '\r\n',
  ]) await raw(s, text, 400);
  assert.doesNotMatch(s.errors(), /Exception in thread/, 'an error that nothing catches ends an Android app');
  assert.equal((await fetch(s.base)).status, 200);
});

test('nonsense from the connected device never ends the app either', async () => {
  const s = await launch(join(work, 'nonsense2'), [], true);
  const head = (m, path, length) => `${m} /tok/${path} HTTP/1.1\r\nCookie: ${s.cookie}\r\nContent-Length: ${length}\r\n\r\n`;
  const id = (await start(s, Buffer.alloc(9), 'a.bin')).id;
  for (const body of ['size=5&name=%zz&key=k', 'size=-1&name=a&key=k', 'size=9e9&name=a&key=k', 'hidden=%'])
    for (const path of ['start', 'seen', 'end']) await raw(s, head('POST', path, body.length) + body, 400);
  for (const p of [`chunk/${id}/-1`, `chunk/${id}/99999999999`, `chunk/${id}/1`, 'chunk//0', 'chunk/x']) await raw(s, head('PUT', p, 9) + '123456789', 400);
  await raw(s, `GET /tok/file/x HTTP/1.1\r\nCookie: ${s.cookie}\r\nRange: bytes=99999999999999999999-\r\n\r\n`, 400);
  assert.doesNotMatch(s.errors(), /Exception in thread/);
  assert.equal(await state(s), 'allowed');
});

test('strangers who hold connections open do not lock the connected device out', async () => {
  const s = await launch(join(work, 'crowd'), [], true), held = [];
  for (let i = 0; i < 80; i++) held.push(net.connect(s.port, '127.0.0.1').on('error', () => {}));
  await new Promise(r => setTimeout(r, 6500));
  const answered = await raw(s, `GET /tok/files HTTP/1.1\r\nCookie: ${s.cookie}\r\n\r\n`, 2000);
  held.forEach(c => c.destroy());
  assert.match(answered, /^HTTP\/1.1 200/);
});

test('knows which addresses are on its own network', async () => {
  const s = await launch(join(work, 'near'), [], false);
  for (const [a, b, n, same] of [['80.1.2.3', '80.1.2.9', 24, true], ['80.1.2.3', '80.1.3.9', 24, false], ['80.1.3.3', '80.1.2.9', 23, true],
    ['2001:db8:1:2::5', '2001:db8:1:2:9::1', 64, true], ['2001:db8:1:3::5', '2001:db8:1:2::5', 64, false], ['80.1.2.3', '2001:db8::1', 24, false], ['80.1.2.3', '80.1.2.3', 0, false]]) {
    const seen = s.said().split('SAME').length;
    s.type(`same ${a},${b},${n}`);
    while (s.said().split('SAME').length === seen) await new Promise(r => setTimeout(r, 20));
    assert.equal(s.said().split('SAME ').at(-1).startsWith(String(same)), true, `${a} ${b}/${n}`);
  }
});

test('the page can not be put inside another page, and loads nothing from elsewhere', async () => {
  const s = await launch(join(work, 'frame'), [], false), rules = (await fetch(s.base)).headers.get('content-security-policy') ?? '';
  for (const rule of ["default-src 'none'", "frame-ancestors 'none'", "connect-src 'self'"]) assert.ok(rules.includes(rule), rule);
});

test('server itself is much faster than the 34 MB/s goal', async () => {
  const s = await launch(join(work, 'e')), data = randomBytes(CHUNK * 64);
  const p = await start(s, data, 'speed.bin');
  const t = performance.now(), todo = pieces(p.missing);
  await Promise.all([1, 2, 3, 4].map(async () => { while (todo.length) await put(s, p.id, todo.shift(), data); }));
  const rate = data.length / 1000 / (performance.now() - t);
  console.log(`localhost: ${rate.toFixed(0)} MB/s`);
  assert.ok(rate > 100);
});
