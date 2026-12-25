// Runs the Safari page in headless Chrome at iPhone size: sends files through two dropped requests,
// checks they arrive intact, measures smoothness and saves pictures in build/shots.
// Also connects, refuses and disconnects the way two people would. Run: node tools/test/page.mjs [iphone|small|mac|stall|deaf]
// stall: every connection goes silent after 900 KB.
// deaf: pieces arrive, but the page never gets the phone's answers to them. Seen with Safari on a Mac on 2026-12-25.
import { spawn } from 'node:child_process';
import net from 'node:net';
import { createHash } from 'node:crypto';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const agents = {
  iphone: { width: 393, height: 760, mobile: true, agent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1' },
  small: { width: 320, height: 500, mobile: true, dark: true, agent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1' },
  mac: { width: 1280, height: 760, mobile: false, dark: true, agent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Safari/605.1.15' },
};
agents.stall = agents.deaf = agents.mac;
const broken = ['stall', 'deaf'].includes(process.argv[2]);
const which = process.argv[2] ?? 'iphone', received = `build/webtest/received-${which}`;
rmSync(received, { recursive: true, force: true });
mkdirSync('build/webtest', { recursive: true });
writeFileSync('build/webtest/offer.bin', Buffer.alloc(3e6, 7));
const phone = spawn('C:/Program Files/Android/Android Studio/jbr/bin/java.exe', ['-cp', 'build/laptop/drop.jar', 'dev.hotspotdrop.laptop.LaptopKt',
  'android/app/src/main/assets/index.html', received, 'one', '0', 'build/webtest/offer.bin']);
let said = '';
let base = await new Promise(ok => phone.stdout.on('data', d => { said += d; const m = /PORT (\d+)/.exec(said); if (m) ok(`http://127.0.0.1:${m[1]}/`); }));
if (broken) {
  const to = +new URL(base).port;
  const proxy = net.createServer(c => {
    const up = net.connect(to, '127.0.0.1');
    let passed = 0, mute = false;
    c.on('data', d => {
      if (which === 'deaf') { mute ||= d.subarray(0, 4).toString() === 'PUT '; up.write(d); }
      else if ((passed += d.length) < 9e5) up.write(d);
    });
    up.on('data', d => { if (!mute) c.write(d); });
    for (const [a, b] of [[c, up], [up, c]]) { a.on('error', () => {}); a.on('close', () => { if (!(mute && a === up)) b.destroy(); }); }
  });
  await new Promise(ok => proxy.listen(0, '127.0.0.1', ok));
  proxy.unref();
  base = `http://127.0.0.1:${proxy.address().port}/`;
}
const tell = line => phone.stdin.write(line + '\n');
const profile = mkdtempSync(join(tmpdir(), 'drop-page-'));
const chrome = spawn('C:/Program Files/Google/Chrome/Application/chrome.exe',
  ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--no-first-run', 'about:blank']);
const port = await new Promise((ok, no) => {
  let s = '';
  chrome.stderr.on('data', d => { s += d; const m = /127\.0\.0\.1:(\d+)/.exec(s); if (m) ok(m[1]); });
  setTimeout(() => no(new Error('Chrome did not start: ' + s)), 15000).unref();
});
const [tab] = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).filter(t => t.type === 'page');
const ws = new WebSocket(tab.webSocketDebuggerUrl);
await new Promise(r => { ws.onopen = r; });
let id = 0; const waiting = new Map(), problems = [];
ws.onmessage = e => {
  const m = JSON.parse(e.data);
  if (m.id) { waiting.get(m.id)(m); waiting.delete(m.id); }
  if (m.method === 'Runtime.exceptionThrown') problems.push(m.params.exceptionDetails.exception?.description);
};
const cdp = (method, params = {}) => new Promise(r => { waiting.set(++id, r); ws.send(JSON.stringify({ id, method, params })); });
const js = async code => {
  const { result } = await cdp('Runtime.evaluate', { expression: `(async()=>{${code}})()`, awaitPromise: true, returnByValue: true });
  if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception.description);
  return result.result.value;
};
mkdirSync('build/shots', { recursive: true });
const shot = async name => writeFileSync(`build/shots/page-${which}-${name}.png`, Buffer.from((await cdp('Page.captureScreenshot')).result.data, 'base64'));
const sleep = ms => new Promise(r => setTimeout(r, ms));

try {
  await cdp('Runtime.enable'); await cdp('Page.enable');
  const as = agents[process.argv[2] ?? 'iphone'];
  await cdp('Emulation.setUserAgentOverride', { userAgent: as.agent });
  await cdp('Emulation.setTouchEmulationEnabled', { enabled: as.mobile, maxTouchPoints: as.mobile ? 5 : 1 });
  await cdp('Emulation.setDeviceMetricsOverride', { width: as.width, height: as.height, deviceScaleFactor: 2, mobile: as.mobile });
  await cdp('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: as.dark ? 'dark' : 'light' }] });
  const see = async (id, text) => {
    for (let i = 0; i < 60; i++) { if ((await js(`return document.getElementById('${id}').textContent`)).includes(text)) return; await sleep(100); }
    throw new Error(`"${text}" never appeared. ` + await js('return document.body.innerText'));
  };
  let shown = -1;
  const connect = async (link, answer, shots) => {
    await cdp('Page.navigate', { url: base + link + '/' });
    await sleep(400);
    await see('doortitle', 'Connect to Laptop test?');
    if (shots) { await sleep(1500); await shot('0a-connect'); }
    await js(`document.getElementById('join').click()`);
    await see('doortitle', 'Type the number');
    for (let i = 0; i < 30 && said.lastIndexOf('ASKING') === shown; i++) await sleep(100);
    shown = said.lastIndexOf('ASKING');
    const code = said.slice(shown + 7, shown + 11);
    if (await js(`return document.documentElement.outerHTML.includes('${code}')`)) throw new Error('The page knows the number');
    if (answer === 'decline') return tell('decline ' + code);
    const type = async text => { for (const c of text) { await cdp('Input.insertText', { text: c }); await sleep(120); } };
    if (await js(`return document.activeElement.id`) !== 'number') throw new Error('The field has no focus');
    await type(code === '1111' ? '2222' : '1111');
    await see('doortext', '2 tries left');
    await sleep(500);
    await type(code.slice(0, 2));
    if (shots) { await sleep(600); await shot('0b-number'); }
    await type(code.slice(2));
  };
  if (broken) {
    await connect('one', 'type');
    await see('device', 'Connected to');
    const hash = await js(`const data = new Uint8Array(42e6);
      for (let i = 0; i < data.length; i += 65536) crypto.getRandomValues(data.subarray(i, Math.min(i + 65536, data.length)));
      const dt = new DataTransfer(); dt.items.add(new File([data], 'paper.pdf'));
      const input = document.getElementById('pick'); input.files = dt.files; input.dispatchEvent(new Event('change'));
      return [...new Uint8Array(await crypto.subtle.digest('SHA-256', data))].map(x => x.toString(16).padStart(2, '0')).join('');`);
    const t = performance.now();
    while (await js(`return running`) && performance.now() - t < 40000) { await sleep(500); }
    const text = await js(`return document.getElementById('live').innerText`), seconds = (performance.now() - t) / 1000;
    if (await js(`return running`)) throw new Error('Still stuck after 40 s: ' + text.replace(/\s+/g, ' '));
    console.log(JSON.stringify({ seconds, text, intact: createHash('sha256').update(readFileSync(join(received, 'paper.pdf'))).digest('hex') === hash, problems }, null, 1));
  } else {
  await connect('one', 'decline');
  await see('doortitle', 'Not connected');
  tell('invite two'); await sleep(300);
  await connect('two', 'type', true);
  await see('device', 'Connected to');
  await cdp('Page.reload'); await sleep(400);
  await see('device', 'Connected to');
  await sleep(1800);
  await shot('1-ready');
  await js(`
    const send = XMLHttpRequest.prototype.send; window.cuts = 0; let calls = 0;
    XMLHttpRequest.prototype.send = function (b) { calls++; setTimeout(() => { send.call(this, b); if (calls > 20 && cuts < 2) { cuts++; this.abort(); } }, 250 + Math.random() * 250); };
    window.data = new Uint8Array(200e6);
    for (let i = 0; i < data.length; i += 65536) crypto.getRandomValues(data.subarray(i, Math.min(i + 65536, data.length)));
    const dt = new DataTransfer();
    dt.items.add(new File([data], 'IMG_4821.MOV')); dt.items.add(new File([data.subarray(0, 20e6)], 'IMG_4822.HEIC'));
    window.gaps = []; let last = performance.now(); (function f() { const n = performance.now(); gaps.push(n - last); last = n; requestAnimationFrame(f); })();
    const input = document.getElementById('pick'); input.files = dt.files; input.dispatchEvent(new Event('change'));`);
  await sleep(450); await shot('2-loading');
  await sleep(3200); await shot('3-sending');
  for (let i = 0; i < 100 && await js(`return running`); i++) await sleep(200);
  await sleep(2500); await shot('4-sent');
  const out = await js(`
    const s = gaps.slice(5).sort((a, b) => a - b);
    const hash = [...new Uint8Array(await crypto.subtle.digest('SHA-256', data))].map(x => x.toString(16).padStart(2, '0')).join('');
    return { title: document.getElementById('doing').textContent, cuts, hash, frames: s.length, median: s[s.length >> 1], p99: s[Math.floor(s.length * .99)],
      wide: document.documentElement.scrollWidth > innerWidth, resting: !scene.running };`);
  await js(`document.getElementById('open').click()`);
  await sleep(800); await shot('5-files');
  // Photos are developed into colour once they have landed.
  await js(`document.getElementById('close').click(); const c = document.createElement('canvas'); c.width = 900; c.height = 1200; const p = c.getContext('2d'); const d = new DataTransfer();
    for (let i = 0; i < 9; i++) { p.fillStyle = 'hsl(' + i * 40 + ',60%,70%)'; p.fillRect(0, 0, 900, 1200); p.fillStyle = 'hsl(' + (i * 40 + 120) + ',45%,35%)'; p.beginPath(); p.arc(450, 1000, 520, 0, 7); p.fill();
      d.items.add(new File([await new Promise(r => c.toBlob(r, 'image/jpeg'))], 'IMG_50' + i + '.JPG', { type: 'image/jpeg' })); }
    const input = document.getElementById('pick'); input.files = d.files; input.dispatchEvent(new Event('change'));`);
  await sleep(1900); await shot('5b-photos-flying');
  const inColour = () => js(`return scene.sheets.length === 9 && scene.sheets.every(s => s.place === 0 && s.colour.value === 1) && !scene.running`);
  for (let i = 0; i < 60 && !await inColour(); i++) await sleep(100);
  await shot('5c-photos-landed');
  if (!await inColour()) throw new Error('The photos did not land in colour');
  await js(`document.getElementById('leave').click()`);
  await see('doortitle', 'Disconnected');
  await sleep(1500); await shot('6-disconnected');
  if ((await fetch(base + 'two/files')).status !== 403) throw new Error('Still reachable after disconnecting');
  const arrived = createHash('sha256').update(readFileSync(join(received, 'IMG_4821.MOV'))).digest('hex');
  console.log(JSON.stringify({ ...out, hash: undefined, intact: arrived === out.hash, problems }, null, 1));
  }
} finally {
  await Promise.race([cdp('Browser.close'), sleep(2000)]);
  chrome.kill();
  phone.kill();
}
