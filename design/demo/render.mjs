// Stills:  node design/demo/render.mjs still 1 2.5 9.9     Film:  node design/demo/render.mjs film
import { spawn } from 'node:child_process';
import { mkdirSync, mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
const [mode, ...times] = process.argv.slice(2), here = import.meta.dirname, out = resolve(here, '../../build/film'); mkdirSync(out, { recursive: true });
const chrome = spawn('C:/Program Files/Google/Chrome/Application/chrome.exe', ['--headless=new', '--remote-debugging-port=0', '--user-data-dir=' + mkdtempSync(join(tmpdir(), 'hd-film-')), '--window-size=1920,1080', 'about:blank']);
const ws = new WebSocket(await new Promise(ok => { let s = ''; chrome.stderr.on('data', d => { s += d; const m = /ws:\/\/\S+/.exec(s); if (m) ok(m[0]); }); }));
await new Promise(ok => ws.onopen = ok);
let id = 0; const wait = new Map();
ws.onmessage = e => { const m = JSON.parse(e.data); if (m.method === 'Runtime.exceptionThrown') console.error(m.params.exceptionDetails.exception?.description); wait.get(m.id)?.(m); };
const send = (method, params = {}, sessionId) => new Promise((ok, no) => { wait.set(++id, m => m.error ? no(new Error(m.error.message)) : ok(m.result)); ws.send(JSON.stringify({ id, method, params, sessionId })); });
try {
  const { targetId } = await send('Target.createTarget', { url: 'about:blank' }), { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
  await send('Runtime.enable', {}, sessionId); await send('Page.enable', {}, sessionId);
  const js = async expression => { const r = await send('Runtime.evaluate', { expression: `(async()=>{${expression}})()`, awaitPromise: true, returnByValue: true }, sessionId); if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description); return r.result.value; };
  await send('Page.navigate', { url: pathToFileURL(join(here, 'film.html')).href + '#' + mode }, sessionId);
  for (let i = 0; i < 100 && !await js(`return typeof encode === 'function'`).catch(() => false); i++) await new Promise(r => setTimeout(r, 100));
  console.log('font loaded:', await js('return await ready'));
  if (mode === 'still') for (const t of times) { const u = await js(`draw(ctx, ${t}); return ctx.canvas.toDataURL('image/jpeg', .92)`); writeFileSync(join(out, `t${Number(t).toFixed(2).padStart(5, '0')}.jpg`), Buffer.from(u.split(',')[1], 'base64')); }
  else if (mode === 'jumps') {   // Frames that change far more than the ones around them.
    console.log(await js(`const c=new OffscreenCanvas(480,270),x=c.getContext('2d',{willReadFrequently:true});let last,d=[];
      for(let i=0;i<DURATION*60;i++){draw(ctx,i/60);x.drawImage(ctx.canvas,0,0,480,270);const a=x.getImageData(0,0,480,270).data;let n=0;if(last)for(let k=0;k<a.length;k+=4)n+=Math.abs(a[k]-last[k]);d.push(n/1000);last=a;}
      const out=[];for(let i=2;i<d.length-2;i++){const m=Math.max(d[i-2],d[i-1],d[i+1],d[i+2]);if(d[i]>12&&d[i]>m*1.7)out.push((i/60).toFixed(3)+'s '+d[i].toFixed(0)+' vs '+m.toFixed(0));}
      let still=0,longest=[0,0];d.forEach((v,i)=>{if(v<.05){still++;if(still>longest[0])longest=[still,i];}else still=0;});
      return 'jumps: '+(out.join(', ')||'none')+' | longest still stretch: '+(longest[0]/60).toFixed(1)+' s, ending at '+(longest[1]/60).toFixed(1)+' s';`));
  } else {
    const t0 = Date.now(), n = await js('return (await encode()).length'), parts = [];
    for (let a = 0; a < n; a += 3e6) parts.push(Buffer.from(await js(`let s='';const m=movie.subarray(${a},${a + 3e6});for(let i=0;i<m.length;i+=32768)s+=String.fromCharCode(...m.subarray(i,i+32768));return btoa(s)`), 'base64'));
    writeFileSync(join(out, 'hotspot-drop-redesign.mp4'), Buffer.concat(parts)); console.log((n / 1e6).toFixed(1), 'MB in', (Date.now() - t0) / 1000, 's');
  }
} finally { chrome.kill(); }
