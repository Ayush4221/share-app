/* Hotspot Drop, redesign film. A pure function of time: draw(ctx, t) paints any moment on its own.
   Screens are 390 x 844. Everything is a line drawing; colour belongs only to photos that have landed. */
const INK = '#111', PAPER = '#fff', MID = '#5c5c5c', PALE = '#e8e8e6', FONT = 'Arimo, Arial, sans-serif';
const DURATION = 28;
let g, T = 0;

/* ---------- time ---------- */
const clamp = (x, a = 0, b = 1) => Math.max(a, Math.min(b, x));
const seg = (a, b, t = T) => clamp((t - a) / (b - a));
const lerp = (a, b, p) => a + (b - a) * p;
const curve = (x1, y1, x2, y2) => x => {
  if (x <= 0) return 0; if (x >= 1) return 1;
  let a = 0, b = 1, u = x;
  for (let i = 0; i < 30; i++) { u = (a + b) / 2; const v = 3 * u * (1 - u) ** 2 * x1 + 3 * u * u * (1 - u) * x2 + u ** 3; v < x ? a = u : b = u; }
  return 3 * u * (1 - u) ** 2 * y1 + 3 * u * u * (1 - u) * y2 + u ** 3;
};
const travel = curve(.45, 0, .1, 1), arrive = curve(.16, 1, .3, 1), pen = curve(.5, .05, .3, 1);
const ring = (t, size, hz, fade) => t <= 0 ? 0 : size * Math.exp(-fade * t) * Math.sin(2 * Math.PI * hz * t);

/* The story */
const S = {
  tapNew: 1.7, qr: 1.85, phoneIn: 2.6, lock: 4.1, pill: 4.35, tapOpen: 5.1, page: 5.25, tapConnect: 6.7, ask: 6.85,
  tapAllow: 9.5, solid: 9.65, tapChoose: 11.8, picker: 11.95, select: 12.6, tapAdd: 14.1, lift: 14.2,
  send: 15.4, done: 21.45, tapLeave: 24.4, leave: 24.55,
};
const FILES = 12, GAP = .46, FLIGHT = .86;
const takeOff = i => S.send + i * GAP, landing = i => takeOff(i) + FLIGHT;

/* ---------- lines ---------- */
const at = (M, x, y, z = 0) => [M[0] * x + M[2] * y + M[4], M[1] * x + M[3] * y + M[5] - z];
const mix = (A, B, p) => A.map((a, i) => lerp(a, B[i], p));
function trace(pts, close) { g.beginPath(); pts.forEach(([x, y], i) => i ? g.lineTo(x, y) : g.moveTo(x, y)); if (close) g.closePath(); }
function line(pts, { w = 1.5, from = 0, to = 1, dash, close, fill, ink = INK, cap = 'round' } = {}) {
  if (fill) { trace(pts, true); g.fillStyle = fill; g.fill(); }
  if (to <= from || !w) return;
  g.lineWidth = w; g.strokeStyle = ink; g.lineJoin = 'round'; g.lineCap = dash ? 'butt' : cap;
  if (from === 0 && to === 1) { g.setLineDash(dash || []); trace(pts, close); g.stroke(); g.setLineDash([]); return; }
  const all = close ? [...pts, pts[0]] : pts, len = [0];
  for (let i = 1; i < all.length; i++) len.push(len[i - 1] + Math.hypot(all[i][0] - all[i - 1][0], all[i][1] - all[i - 1][1]));
  const total = len.at(-1), a = from * total, b = to * total, part = [];
  const point = d => { let i = 1; while (i < len.length - 1 && len[i] < d) i++; const p = (d - len[i - 1]) / (len[i] - len[i - 1] || 1); return [lerp(all[i - 1][0], all[i][0], p), lerp(all[i - 1][1], all[i][1], p)]; };
  part.push(point(a)); all.forEach((p, i) => { if (len[i] > a && len[i] < b) part.push(p); }); part.push(point(b));
  g.setLineDash(dash || []); trace(part); g.stroke(); g.setLineDash([]);
}
function round(x, y, w, h, r) {
  const o = [], corner = (cx, cy, a) => { for (let i = 0; i <= 8; i++) { const q = a + i / 8 * Math.PI / 2; o.push([cx + r * Math.cos(q), cy + r * Math.sin(q)]); } };
  corner(x + r, y + r, Math.PI); corner(x + w - r, y + r, -Math.PI / 2); corner(x + w - r, y + h - r, 0); corner(x + r, y + h - r, Math.PI / 2);
  return o;
}
const circle = (x, y, r, n = 22) => Array.from({ length: n }, (_, i) => [x + r * Math.cos(i / n * 2 * Math.PI), y + r * Math.sin(i / n * 2 * Math.PI)]);
function text(s, x, y, { size = 16, weight = 400, align = 'left', ink = INK, alpha = 1, knock, track = 0 } = {}) {
  if (alpha <= .01) return;
  g.save(); g.globalAlpha *= alpha; g.font = `${weight} ${size}px ${FONT}`; g.textAlign = align; g.letterSpacing = track + 'px';
  g.translate(x, y); g.rotate(.0003); x = y = 0;   // Too small to see, but it stops the browser snapping moving words to whole pixels.
  if (knock) { g.strokeStyle = knock; g.lineWidth = 6; g.lineJoin = 'round'; g.strokeText(s, x, y); }
  g.fillStyle = ink; g.fillText(s, x, y); g.restore();
}
/* Words come up into place and leave faster than they came. */
const shown = (a, b) => seg(a, a + .3) * (1 - seg(b - .15, b));
function words(a, b, title, body = [], y = 470) {
  const alpha = shown(a, b); if (!alpha) return;
  const dy = (1 - arrive(seg(a, a + .5))) * 12;
  text(title, 24, y + dy, { size: 31, weight: 600, track: -.8, alpha });
  body.forEach((s, i) => text(s, 24, y + 31 + i * 22 + dy, { size: 16, ink: '#333', alpha }));
}

/* ---------- photos: the same shapes as lines and as colour ---------- */
const hill = (f, fill, base = 92) => ({ fill, pts: [...Array.from({ length: 23 }, (_, i) => [4 + i * 3, f(4 + i * 3)]), [70, base], [4, base]] });
const box = (x, y, w, h, fill) => ({ fill, pts: [[x, y], [x + w, y], [x + w, y + h], [x, y + h]] });
const disc = (x, y, r, fill) => ({ fill, pts: circle(x, y, r) });
const peaks = (list, fill, base = 92) => ({ fill, pts: [...list, [70, base], [4, base]] });
const leaf = (x, y, l, a, fill) => { const o = []; for (let i = 0; i <= 10; i++) o.push([i / 10, Math.sin(i / 10 * Math.PI) * .2]); for (let i = 9; i > 0; i--) o.push([i / 10, -Math.sin(i / 10 * Math.PI) * .2]);
  return { fill, pts: o.map(([u, v]) => [x + l * (u * Math.cos(a) - v * Math.sin(a)), y + l * (u * Math.sin(a) + v * Math.cos(a))]) }; };
const PHOTOS = [
  [box(4, 4, 66, 88, '#8fc6e2'), disc(52, 24, 7, '#ffe08a'), peaks([[4, 52], [20, 30], [33, 48], [46, 36], [70, 58]], '#6388ab'), hill(x => 62 + 5 * Math.sin(x / 9), '#3f7d5b'), hill(x => 78 + 1.5 * Math.sin(x / 5), '#2c6480')],
  [box(4, 4, 66, 88, '#f8a55f'), disc(37, 46, 14, '#ffeab3'), hill(() => 56, '#cf5570'), hill(x => 70 + 2 * Math.sin(x / 5), '#96406b'), hill(x => 81 + 2 * Math.sin(x / 6 + 2), '#5d2a56')],
  [box(4, 4, 66, 88, '#273765'), disc(54, 19, 5, '#fff2c4'), box(8, 44, 14, 48, '#43548f'), box(46, 36, 15, 56, '#43548f'), box(22, 28, 17, 64, '#141b38'), box(39, 58, 9, 34, '#1d2750'), box(26, 34, 3.5, 4, '#ffd36b'), box(32, 42, 3.5, 4, '#ffd36b'), box(26, 56, 3.5, 4, '#ffd36b'), box(51, 46, 3.5, 4, '#ffd36b'), box(12, 54, 3.5, 4, '#ffd36b')],
  [box(4, 4, 66, 88, '#2ea19d'), disc(28, 32, 17, '#ff8f33'), disc(28, 32, 13, '#ffc27a'), disc(51, 60, 15, '#ff8f33'), disc(51, 60, 11.5, '#ffc27a'), disc(23, 73, 11, '#f4732a')],
  [box(4, 4, 66, 88, '#f3c3bf'), leaf(37, 90, 74, -1.57, '#2f7d57'), leaf(37, 88, 58, -2.2, '#58a872'), leaf(37, 88, 58, -.94, '#58a872'), leaf(37, 90, 38, -2.7, '#22604a'), leaf(37, 90, 34, -.45, '#22604a')],
  [box(4, 4, 66, 88, '#cbe2f1'), hill(x => 58 - 9 * Math.sin((x - 4) / 24), '#ffffff'), box(34, 38, 17, 15, '#dc4632'), { fill: '#6d2a2a', pts: [[31, 39], [42.5, 27], [54, 39]] }, { fill: '#2b614d', pts: [[14, 58], [20, 34], [26, 58]] }, hill(x => 74 + 4 * Math.sin(x / 11), '#e9f3f9')],
];
const photo = i => i % 12 < 6 ? PHOTOS[i % 6] : PHOTOS[(i * 5 + 2) % 6].map(s => ({ fill: s.fill, pts: s.pts.map(([x, y]) => [74 - x, y]) }));

/* One sheet. place(u, v) says where each point of the paper is, so it can bend. */
function sheet(place, i, colour, { alpha = 1 } = {}) {
  const edge = [];
  for (let k = 0; k < 8; k++) edge.push([k / 8 * 74, 0]); for (let k = 0; k < 10; k++) edge.push([74, k / 10 * 96]);
  for (let k = 0; k < 8; k++) edge.push([74 - k / 8 * 74, 96]); for (let k = 0; k < 10; k++) edge.push([0, 96 - k / 10 * 96]);
  const to = pts => pts.map(([u, v]) => place(u, v));
  g.save(); g.globalAlpha *= alpha;
  line(to(edge), { fill: PAPER, w: 1.3, close: true });
  const shapes = photo(i);
  if (colour < 1) shapes.forEach(s => line(to(s.pts), { fill: PAPER, w: .85, close: true }));
  if (colour > 0) {
    g.save();
    if (colour < 1) { const v = 96 * (1 - colour), band = [];
      for (let k = 0; k <= 8; k++) band.push([k / 8 * 74, v]); for (let k = 0; k <= 10; k++) band.push([74, lerp(v, 96, k / 10)]);
      for (let k = 0; k <= 8; k++) band.push([74 - k / 8 * 74, 96]); for (let k = 0; k <= 10; k++) band.push([0, lerp(96, v, k / 10)]);
      trace(to(band), true); g.clip(); }
    shapes.forEach(s => { trace(to(s.pts), true); g.fillStyle = s.fill; g.fill(); });
    g.restore();
  }
  g.restore();
}
const flat = (x, y, k) => (u, v) => [x + (u - 37) * k, y + (v - 48) * k];

/* ---------- the two phones ---------- */
const iso = (k, x, y) => [.86 * k, .2 * k, -.5 * k, .52 * k, x, y];
const DROID = iso(1.08, 138, 226), APPLE = iso(1.04, 288, 262), FACING = [4.137, 0, 0, 4.137, -12, 0];
const lying = M => clamp(M[1] / (.2 * 1.06));
const moved = (M, x, y) => [M[0], M[1], M[2], M[3], M[4] + x, M[5] + y];
function phone(M, kind, solid = 1, { inside, alpha = 1, edge = 1 } = {}) {
  const r = kind === 'droid' ? 15 : 18, to = pts => pts.map(([x, y]) => at(M, x, y));
  const body = to(round(0, 0, 100, 204, r)), glass = to(round(4, 4, 92, 196, r - 4)), deep = 9 * lying(M) * seg(.55, 1, solid);
  const lens = kind === 'droid' ? circle(50, 13, 2.6) : round(37, 10, 26, 7.5, 3.7);
  g.save(); g.globalAlpha *= alpha;
  if (solid < 1) {
    line(body, { w: 1.35, dash: [6, 5], from: solid, close: true });
    line(to(lens), { w: .9, dash: [3, 3], from: solid, close: true });
  }
  if (solid > 0) {
    if (deep > .3) {
      line(body.map(([x, y]) => [x, y + deep]), { fill: PAPER, w: 1.5, close: true });
      for (let d = deep - .8; d > 0; d -= .8) { trace(body.map(([x, y]) => [x, y + d]), true); g.fillStyle = PAPER; g.fill(); }
    }
    if (solid === 1) { trace(body, true); g.fillStyle = PAPER; g.fill(); }
    g.save(); g.globalAlpha *= edge;
    line(body, { w: 1.6, to: solid, close: true });
    line(glass, { w: .9, to: solid, close: true }); line(to(lens), { w: .9, to: solid, close: true }); g.restore();
  }
  if (inside) inside(M);
  g.restore();
}
/* The receiving phone fills with hatching, from the bottom, exactly as far as the job has come. */
function fillLevel(M, p) {
  if (p <= 0) return;
  const top = lerp(200, 28, p), to = pts => pts.map(([x, y]) => at(M, x, y));
  g.save(); trace(to(round(4, 4, 92, 196, 11)), true); g.clip(); trace(to([[0, top], [100, top], [100, 204], [0, 204]]), true); g.clip();
  for (let i = -40; i < 90; i++) line(to([[-10, i * 5], [110, i * 5 - 74]]), { w: .8 });
  g.restore(); line(to([[4, top], [96, top]]), { w: 1.2 });
}

/* ---------- moving paper ---------- */
const LIFT = 6.2;
const pile = (M, level) => { const c = at(M, 50, 76); return [c[0], c[1] - 14 - level * LIFT]; };
const paper = (cx, cy, k, turn = 0, bend = 0, flutter = 0, isoness = 1) => (u, v) => {
  const a = u - 37, b = v - 48, x = a * Math.cos(turn) - b * Math.sin(turn), y = a * Math.sin(turn) + b * Math.cos(turn), M = mix([1, 0, 0, 1, 0, 0], [.86, .2, -.5, .52, 0, 0], isoness);
  const z = bend * ((b / 48) ** 2 - .33) + flutter * Math.sin(v * .075 + T * 13);
  return [cx + k * (M[0] * x + M[2] * y), cy + k * (M[1] * x + M[3] * y) - z];
};
/* Every landing pushes the phone and the pile down a little, and they come back. */
const knock = M => { let y = 0; for (let i = 0; i < FILES; i++) y += ring(T - landing(i), 3.4, 2.6, 7); return y; };
const progress = () => { let p = 0; for (let i = 0; i < FILES; i++) p += seg(takeOff(i) + .1, landing(i)) / FILES; return p; };

/* Both screens show the same flight at the same moment. */
function crossing(where) {
  const dip = knock(), order = [];
  for (let i = 0; i < FILES; i++) {
    const a = takeOff(i), p = travel(seg(a, a + FLIGHT)), start = pile(APPLE, FILES - 1 - i), end = pile(DROID, i);
    if (T < a) { if (where === 'apple' ? T < liftEnd(i) : T < S.lift + .5 + (FILES - 1 - i) * .05) continue;
      const wait = where === 'apple' ? 0 : (1 - arrive(seg(S.lift + .5 + (FILES - 1 - i) * .05, S.lift + 1 + (FILES - 1 - i) * .05))) * 26;
      order.push({ z: -100 + (FILES - i), draw: () => sheet(paper(start[0], start[1] - wait, 1.02), i, 0, { alpha: wait ? 1 - wait / 26 : 1 }) }); continue; }
    if (p < 1) {
      const x = lerp(start[0], end[0], p), y = lerp(start[1], end[1], p) - 4 * 58 * p * (1 - p) * (1 - .25 * i / FILES);
      order.push({ z: 200 + i, draw: () => sheet(paper(x, y, 1.02 + .1 * Math.sin(Math.PI * p), -.3 * Math.sin(Math.PI * p), 15 * Math.sin(2 * Math.PI * p), 1.8 * Math.sin(Math.PI * p)), i, 0) });
    } else {
      const since = T - a - FLIGHT, settle = Math.exp(-7 * since), gone = where === 'droid' ? rowFlight(i) : null;
      if (gone) continue;
      order.push({ z: i, draw: () => sheet(paper(end[0], end[1] + dip * (.4 + .6 * i / FILES), 1.02, 0, -11 * settle * Math.cos(since * 17)), i, seg(a + FLIGHT - .06, a + FLIGHT + .42)) });
    }
  }
  order.sort((a, b) => a.z - b.z).forEach(o => o.draw());
}
/* The two newest sheets leave the pile and lie down as pictures in the list. */
const ROW = [564, 626, 688];
function rowFlight(i) {
  const n = FILES - 1 - i; if (n > 1) return null;
  const p = travel(seg(S.done + .55 + n * .13, S.done + 1.3 + n * .13)); if (!p) return null;
  const from = pile(DROID, i);
  return paper(lerp(from[0], 43, p), lerp(from[1], ROW[n], p) - 60 * Math.sin(Math.PI * p), lerp(1.02, .5, p), 0, 10 * Math.sin(Math.PI * p), 0, 1 - p);
}

/* ---------- small parts ---------- */
function leader(pts, s, p, x, y, align) { if (p <= 0) return; line(pts, { w: .9, to: pen(clamp(p * 1.6)), cap: 'butt' }); text(s, x, y, { size: 13.5, align, alpha: seg(.5, 1, p) }); }
function measure(p) {   // The dimension line between the phones: the connection itself.
  if (p <= 0) return;
  const a = at(DROID, 0, 204)[0] + 34, b = at(APPLE, 0, 204)[0] + 108, y = 424, m = (a + b) / 2, l = lerp(m, a, pen(p)), r = lerp(m, b, pen(p));
  line([[l, y], [r, y]], { w: 1.1, cap: 'butt' });
  for (const [x, d] of [[l, 1], [r, -1]]) line([[x, y], [x + 9 * d, y - 3.4], [x + 9 * d, y + 3.4]], { fill: INK, w: 0 });
  if (p > .8) for (const x of [a, b]) line([[x, y + 9], [x, y - 9 - 12 * seg(.8, 1, p)]], { w: .8, cap: 'butt' });
}
function touch(x, y, tap, dx = 34, dy = 40) {
  const a = seg(tap - .5, tap - .25) * (1 - seg(tap + .22, tap + .5)); if (!a) return;
  const p = travel(seg(tap - .5, tap - .05)), down = seg(tap - .05, tap + .04) * (1 - seg(tap + .1, tap + .28));
  g.save(); g.globalAlpha = a; g.beginPath(); g.arc(x + dx * (1 - p), y + dy * (1 - p), 22 - 4 * down, 0, 7); g.fillStyle = `rgba(120,120,120,${.34 + .22 * down})`; g.fill(); g.lineWidth = 1.5; g.strokeStyle = 'rgba(255,255,255,.95)'; g.stroke(); g.restore();
}
const pressed = tap => seg(tap - .05, tap + .04) * (1 - seg(tap + .1, tap + .3));
const grey = p => { const v = Math.round(lerp(255, 17, p)); return `rgb(${v},${v},${v})`; };
/* One button bar whose buttons change in place. */
function bar(states, y, h, taps) {
  let i = states.findLastIndex(s => T >= s.t); if (i < 0) return;
  const s = states[i], o = states[i - 1] || s, p = i ? travel(seg(s.t, s.t + .42)) : 1, w = lerp(o.w, s.w, p), f = lerp(o.fill, s.fill, p), press = Math.max(0, ...taps.map(pressed));
  const k = 1 - .03 * press, alpha = lerp(o.off ? 0 : 1, s.off ? 0 : 1, p);
  if (alpha < .01) return;
  g.save(); g.globalAlpha *= alpha;
  const rect = (x, w2, fill) => { g.beginPath(); g.roundRect(x, y, w2, h, h / 2); g.fillStyle = grey(fill); g.fill(); g.lineWidth = 1.5; g.strokeStyle = INK; g.stroke(); };
  const rest = 342 - w - 10;
  if (rest > 40) { rect(24 + w + 10, rest, 0); text((s.s || o.s), 24 + w + 10 + rest / 2, y + h / 2 + 6, { size: 17, weight: 600, align: 'center', alpha: s.s ? seg(.4, 1, p) * seg(40, 110, rest) : 1 - p }); }
  g.save(); g.translate(24 + w / 2, y + h / 2); g.scale(k, k); g.translate(-24 - w / 2, -y - h / 2);
  rect(24, w, f);
  if (i && p < 1) text(o.l, 24 + w / 2, y + h / 2 + 6, { size: 17.5, weight: 600, align: 'center', ink: grey(1 - f), alpha: 1 - seg(0, .4, p) });
  text(s.l, 24 + w / 2, y + h / 2 + 6, { size: 17.5, weight: 600, align: 'center', ink: grey(1 - f), alpha: i ? seg(.35, .9, p) : 1 });
  g.restore(); g.restore();
}
const DIGITS = {
  6: [...Array.from({ length: 12 }, (_, i) => { const q = i / 12; return [(1 - q) ** 2 * 43 + 2 * q * (1 - q) * 12 + q * q * 5, (1 - q) ** 2 * 2 + 2 * q * (1 - q) * 18 + q * q * 58]; }), ...Array.from({ length: 33 }, (_, i) => [28 + 23 * Math.cos(Math.PI - i / 32 * 2 * Math.PI), 60 + 23 * Math.sin(Math.PI - i / 32 * 2 * Math.PI)])],
  1: [[12, 17], [31, 2], [31, 83]],
  2: [...Array.from({ length: 22 }, (_, i) => { const a = (195 + i / 21 * 200) * Math.PI / 180; return [28 + 22.5 * Math.cos(a), 24.5 + 22.5 * Math.sin(a)]; }), [5, 83], [53, 83]],
  7: [[4, 2], [53, 2], [20, 83]],
};
function number(alpha) {   // Written by a pen, on both screens in the same moment.
  if (alpha <= 0) return;
  g.save(); g.globalAlpha *= alpha;
  '6127'.split('').forEach((d, i) => line(DIGITS[d].map(([x, y]) => [34 + i * 86 + x, 500 + y]), { w: 6, to: pen(seg(S.ask + .5 + i * .16, S.ask + 1.05 + i * .16)) }));
  g.restore();
}
function speed(verb) {
  const alpha = shown(S.send, S.done + .2); if (!alpha) return;
  const p = progress(), beat = .4, step = Math.floor((T - S.send) / beat), since = T - S.send - step * beat;
  const read = n => { if (n < 1) return ' 0.0'; const t = n * beat, up = arrive(clamp(t / 1.3)); return (up * (37.1 + 1.6 * Math.sin(t * 2.3) + .7 * Math.sin(t * 5.1))).toFixed(1).padStart(4); };
  g.save(); g.font = `600 84px ${FONT}`; const wide = g.measureText('0').width - 3.5, dot = g.measureText('.').width - 3; g.restore();
  const w = wide * 3 + dot, x = 195 - (w + 58) / 2, now = read(step), old = read(step - 1);
  // Only the digits that changed roll, the last one first.
  g.save(); g.beginPath(); g.rect(x - 4, 452, w + 12, 78); g.clip();
  for (let i = 0; i < 4; i++) {
    const cx = x + (i < 2 ? i * wide + wide / 2 : i === 2 ? 2 * wide + dot / 2 : 2 * wide + dot + wide / 2), q = now[i] === old[i] ? 1 : travel(clamp((since - (3 - i) * .03) / .26)), o = { size: 84, weight: 600, align: 'center', alpha };
    text(now[i], cx, 522 + (1 - q) * 74, o); if (q < 1) text(old[i], cx, 522 - q * 74, o);
  }
  g.restore(); text('MB/s', x + w + 8, 522, { size: 23, weight: 500, alpha });
  const n = Math.min(FILES, 1 + Array.from({ length: FILES }, (_, i) => T > landing(i)).filter(Boolean).length), left = Math.max(1, Math.ceil(landing(FILES - 1) - T));
  line([[24, 556], [366, 556]], { w: .9, cap: 'butt', ink: `rgba(17,17,17,${alpha})` });
  text(`${verb} ${n} of ${FILES}`, 24, 584, { size: 17, weight: 600, alpha }); text(`${Math.round(p * 212)} of 212 MB`, 24, 606, { size: 15, ink: '#444', alpha });
  text(`${left} s left`, 366, 584, { size: 17, weight: 600, align: 'right', alpha });
}
function status(kind, ink = INK) {
  text('9:41', 30, 32, { size: 14.5, weight: 600, ink }); g.lineWidth = 1.2; g.strokeStyle = ink; g.beginPath(); g.roundRect(334, 20.5, 24, 12.5, 3.5); g.stroke(); g.fillStyle = ink; g.beginPath(); g.roundRect(336, 22.5, 16, 8.5, 1.8); g.fill();
  g.beginPath(); kind === 'droid' ? g.arc(195, 25, 6.5, 0, 7) : g.roundRect(140, 12, 110, 30, 15); g.fillStyle = INK; g.fill();
}
const solidity = () => pen(seg(S.solid, S.solid + .95)) * (1 - travel(seg(S.leave, S.leave + .7)));
const linked = () => seg(S.solid + .75, S.solid + 1.25) * (1 - seg(S.leave - .02, S.leave + .22));

/* ---------- QR ---------- */
function code(M, p) {
  if (p <= 0) return;
  const n = QR.length, u = 68 / n;
  g.fillStyle = INK;
  for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) if (QR[y][x] === '1') {
    const far = Math.hypot(x - n / 2, y - n / 2) / (n * .72), s = arrive(clamp(p * 1.9 - far * .9)); if (s <= 0) continue;
    const c = [16 + (x + .5) * u, 50 + (y + .5) * u], h = u * .515 * s;
    trace([[c[0] - h, c[1] - h], [c[0] + h, c[1] - h], [c[0] + h, c[1] + h], [c[0] - h, c[1] + h]].map(([a, b]) => at(M, a, b)), true); g.fill();
  }
}

/* ---------- screen 1: the app ---------- */
function app() {
  g.fillStyle = PAPER; g.fillRect(0, 0, 390, 844);
  const q = travel(seg(S.qr, S.qr + 1.05)) * (1 - travel(seg(S.ask, S.ask + .95))), dip = knock(), M = moved(mix(DROID, FACING, q), 0, dip * (1 - q)), solid = solidity();
  const side = moved(APPLE, 330 * q, 120 * q);
  phone(M, 'droid', 1, { edge: 1 - seg(.86, .99, q), inside: M2 => { fillLevel(M2, progress() * (1 - seg(S.leave, S.leave + .5))); code(M2, seg(S.qr + .3, S.qr + 1.35) * (1 - seg(S.ask, S.ask + .4))); } });
  if (q < 1) phone(side, 'apple', solid);
  if (T > S.lift) crossing('droid');
  measure(linked());
  status('droid');
  const top = a => ({ size: 15, weight: 600, alpha: a }), on = shown(S.solid + .45, S.leave + .15), before = T < S.leave ? 1 - seg(S.solid + .2, S.solid + .4) : seg(S.leave + .2, S.leave + .5), calm = 1 - Math.sin(Math.PI * q) * .999;
  text('Hotspot Drop', 24, 76, top(before * calm)); text('iPhone connected', 24, 76, top(on));
  text("iPhone's hotspot", 366, 76, { size: 15, align: 'right', alpha: before * calm });
  text('Disconnect', 366, 76, { size: 15, align: 'right', alpha: on }); if (on) line([[290, 81], [366, 81]], { w: 1, ink: `rgba(17,17,17,${on})`, cap: 'butt' });
  leader([[258, 334], [282, 402], [292, 402]], 'Nobody yet', T < 4 ? 1 - seg(S.qr, S.qr + .2) : seg(S.leave + .7, S.leave + 1.3), 297, 406.5);
  words(-1, S.qr + .1, 'Not connected', ['Make a new connection to send or receive.', 'You approve it on this phone.']);
  text('Files you receive will be listed here.', 24, 580, { size: 15, ink: MID, alpha: 1 - seg(S.qr, S.qr + .15) }); if (T < S.qr + .15) line([[24, 552], [366, 552]], { w: .9, cap: 'butt', ink: `rgba(17,17,17,${1 - seg(S.qr, S.qr + .15)})` });
  words(S.qr + .7, S.ask + .1, 'Scan this with the iPhone', ['Its camera opens the link. The code works once.'], 556);
  words(S.ask + .4, S.solid + .1, 'iPhone wants to connect', []);
  number(1 - seg(S.solid, S.solid + .2));
  ['Allow it only if the iPhone shows', 'the same number.'].forEach((s, i) => text(s, 24, 626 + i * 22, { ink: '#333', alpha: shown(S.ask + .7, S.solid + .1) }));
  words(S.solid + .6, S.send + .05, 'iPhone connected', ['Choose files on the iPhone,', 'or send some from here.']);
  speed('Receiving');
  words(S.done + .1, S.leave + .15, 'Received 12 files', ['212 MB in 6 s. Saved in Downloads.']);
  words(S.leave + .3, 99, 'Not connected', ['Make a new connection to send or receive.']);
  for (let n = 0; n < 3; n++) {
    const a = seg(S.done + .75 + n * .13, S.done + 1.2 + n * .13); if (!a) continue;
    const y = ROW[n]; line([[24, y - 31], [lerp(24, 366, arrive(a)), y - 31]], { w: .9, cap: 'butt' });
    if (n < 2) { text(`IMG_48${32 - n}.HEIC`, 76, y - 2, { size: 16.5, weight: 600, alpha: a }); text('Received now, 17.7 MB', 76, y + 18, { size: 14.5, ink: '#444', alpha: a }); text('Open', 366, y + 6, { size: 16, weight: 600, align: 'right', alpha: a }); }
    else { text('All 12 files', 24, y + 1, { size: 16.5, weight: 600, alpha: a }); text('212 MB', 366, y + 1, { size: 16, align: 'right', alpha: a }); }
  }
  for (const i of [FILES - 2, FILES - 1]) { const place = rowFlight(i); if (place) sheet(place, i, 1); }   // Over the words they pass.
  bar([{ t: -1, w: 206, fill: 1, l: 'New connection', s: 'Add files' }, { t: S.qr, w: 342, fill: 0, l: 'Cancel' }, { t: S.ask + .25, w: 206, fill: 1, l: 'Allow', s: 'Decline' }, { t: S.solid, w: 342, fill: 1, l: 'Send files' }, { t: S.send - .1, w: 342, fill: 0, l: 'Send files' }, { t: S.leave, w: 206, fill: 1, l: 'New connection', s: 'Add files' }], 760, 58, [S.tapNew, S.tapAllow]);
  line([[140, 834], [250, 834]], { w: 4 });
  touch(170, 800, S.tapNew); touch(90, 803, S.tapAllow); touch(340, 76, S.tapLeave, 20, 60);
}

/* ---------- screen 2: the page on the iPhone ---------- */
const cell = i => [195 + (i % 3 - 1) * 119, 292 + Math.floor(i / 3) * 152];
const liftStart = i => S.lift + (FILES - 1 - i) * .055, liftEnd = i => liftStart(i) + .72;
function camera() {
  g.fillStyle = '#d3d3d0'; g.fillRect(0, 0, 390, 844);
  const near = arrive(seg(S.phoneIn + .3, S.lock)), k = lerp(1.7, 2.35, near), a = lerp(.2, .035, near) + .008 * Math.sin(T * 2.2), c = Math.cos(a) * k, s = Math.sin(a) * k;
  const cx = lerp(150, 196, near), cy = lerp(480, 398, near), M = [c, s, -s, c, cx - c * 50 + s * 84, cy - s * 50 - c * 84];
  phone(M, 'droid', 1, { inside: M2 => code(M2, 1) });
  const f = travel(seg(S.lock - .25, S.lock + .15)), half = lerp(140, 94, f), x = lerp(195, 196, f), y = lerp(400, 398, f);
  for (const [i, j] of [[-1, -1], [1, -1], [1, 1], [-1, 1]]) line([[x + i * half, y + j * (half - 26)], [x + i * half, y + j * half], [x + i * (half - 26), y + j * half]], { w: 4 });
  g.fillStyle = INK; g.fillRect(0, 0, 390, 58); g.fillRect(0, 706, 390, 138);
  g.beginPath(); g.arc(195, 768, 32, 0, 7); g.fillStyle = '#fff'; g.fill(); g.lineWidth = 3; g.strokeStyle = '#fff'; g.beginPath(); g.arc(195, 768, 38, 0, 7); g.stroke();
}
function pill() {
  const a = arrive(seg(S.pill, S.pill + .4)), open = travel(seg(S.page, S.page + .5)); if (!a) return null;
  const k = 1 - .04 * pressed(S.tapOpen); return { a, open, x: lerp(93 + 102 * (1 - k), 0, open), y: lerp(628 + 14 * (1 - a), 0, open), w: lerp(204 * k, 390, open), h: lerp(48, 844, open), r: lerp(24, 0, open) };
}
function page() {
  g.fillStyle = PAPER; g.fillRect(0, 0, 390, 844);
  const solid = solidity(), dip = knock();
  phone(moved(DROID, 0, dip), 'droid', solid, { inside: M => fillLevel(M, progress() * (1 - seg(S.leave, S.leave + .4))) });
  phone(APPLE, 'apple', 1);
  if (T > S.lift && T < S.leave + .3) { g.save(); g.globalAlpha = 1 - seg(S.leave, S.leave + .3); crossing('apple'); g.restore(); }
  measure(linked());
  const on = shown(S.solid + .45, S.leave + .15), before = T < S.leave ? 1 - seg(S.solid + .2, S.solid + .4) : seg(S.leave + .2, S.leave + .5);
  text('Hotspot Drop', 24, 82, { size: 15, weight: 600, alpha: before }); text('Connected to Android phone', 24, 82, { size: 15, weight: 600, alpha: on });
  text('Disconnect', 366, 82, { size: 15, align: 'right', alpha: on }); if (on) line([[290, 87], [366, 87]], { w: 1, ink: `rgba(17,17,17,${on})`, cap: 'butt' });
  leader([[232, 336], [250, 402], [260, 402]], 'This iPhone', seg(S.page + .4, S.page + 1) * (1 - seg(S.ask, S.ask + .2)), 265, 406.5);
  words(S.page + .1, S.ask + .1, 'Connect to this Android?', ['Files go straight from one phone to the other.', 'Its owner has to allow you first.']);
  words(S.ask + .3, S.solid + .1, 'Now allow it there', []);
  number(1 - seg(S.solid, S.solid + .2));
  ['Check that the Android phone', 'shows the same number.'].forEach((s, i) => text(s, 24, 626 + i * 22, { ink: '#333', alpha: shown(S.ask + .7, S.solid + .1) }));
  words(S.solid + .6, S.send + .05, T > S.lift + .3 ? 'Ready to send' : 'Connected', T > S.lift + .3 ? ['12 photos, 212 MB'] : ['Choose photos, videos or any other files.', 'They arrive in full quality.']);
  speed('Sending');
  words(S.done + .1, S.leave + .15, 'Sent 12 files', ['212 MB in 6 s. You can close this page.']);
  words(S.leave + .3, 99, 'Disconnected', ['To connect again, scan a new code.']);
  bar([{ t: 0, w: 342, fill: 1, l: 'Connect' }, { t: S.ask, w: 342, fill: 0, l: 'Waiting for the phone' }, { t: S.solid, w: 342, fill: 1, l: 'Choose files' }, { t: S.send - .1, w: 342, fill: 0, l: 'Add more' }, { t: S.leave, w: 342, fill: 0, l: '', off: 1 }], 692, 58, [S.tapConnect, S.tapChoose]);
  g.fillStyle = '#f0f0ee'; g.fillRect(0, 772, 390, 72); g.beginPath(); g.roundRect(24, 782, 342, 38, 12); g.fillStyle = '#fff'; g.fill(); text('172.20.10.2', 195, 806, { size: 15, align: 'center' }); line([[130, 834], [260, 834]], { w: 4 });
  picker();
}
function picker() {
  const up = arrive(seg(S.picker, S.picker + .55)) * (1 - travel(seg(S.lift + .1, S.lift + .65))); if (T < S.picker || T > S.lift + 1.7) return;
  const y0 = (1 - up) * 740;
  g.save(); g.fillStyle = `rgba(17,17,17,${.28 * up})`; g.fillRect(0, 0, 390, 844);
  g.beginPath(); g.roundRect(0, 128 + y0, 390, 760, [22, 22, 0, 0]); g.fillStyle = '#f4f4f2'; g.fill();
  const n = Math.floor(seg(S.select, S.select + 1.05) * 12 + .001);
  text('Photos', 24, 176 + y0, { size: 22, weight: 600 });
  g.save(); const k = 1 - .05 * pressed(S.tapAdd); g.translate(326, 168 + y0); g.scale(k, k); g.beginPath(); g.roundRect(-44, -19, 88, 38, 19); const on = Math.round(lerp(201, 17, seg(S.select, S.select + .25))); g.fillStyle = `rgb(${on},${on},${on})`; g.fill(); text(n ? `Add ${n}` : 'Add', 0, 6, { size: 16, weight: 600, align: 'center', ink: '#fff' }); g.restore();
  g.restore();
  for (let i = 0; i < FILES; i++) {
    const c = cell(i), p = travel(seg(liftStart(i), liftEnd(i))), end = pile(APPLE, FILES - 1 - i); if (p >= 1) continue;
    const y = T < S.lift ? c[1] + y0 : c[1], tick = arrive(seg(S.select + i * .0875, S.select + i * .0875 + .25)) * (1 - seg(liftStart(i) - .1, liftStart(i)));
    const bend = 22 * Math.sin(Math.PI * p);
    sheet(p ? paper(lerp(c[0], end[0], p), lerp(y, end[1], p) - 50 * Math.sin(Math.PI * p), lerp(1.52, 1.02, p), 0, bend, 0, p) : flat(c[0], y, 1.52 * (1 - .05 * tick)), i, 1 - seg(.35, .85, p));
    if (tick > .08) { g.beginPath(); g.arc(c[0] + 39, y + 55, 12.5 * tick, 0, 7); g.fillStyle = INK; g.fill(); g.lineWidth = 2; g.strokeStyle = '#fff'; g.stroke(); line([[c[0] + 33.5, y + 55], [c[0] + 37.5, y + 59.5], [c[0] + 45, y + 50.5]], { w: 2.2, ink: '#fff', to: tick }); }
  }
}
function iphone() {
  if (T < S.page + .5) camera();
  const p = pill();
  if (p) {
    g.save(); g.beginPath(); g.roundRect(p.x, p.y, p.w, p.h, p.r); g.fillStyle = grey(1 - seg(0, .3, p.open)); g.globalAlpha = p.a; g.fill(); g.clip();
    if (p.open > 0) { g.globalAlpha = seg(.35, .9, p.open); g.translate(0, (1 - p.open) * 60); page(); }
    g.restore(); text('Open in Safari', 195, 658 + 14 * (1 - p.a), { size: 17, weight: 600, align: 'center', ink: '#fff', alpha: p.a * (1 - seg(0, .12, p.open)) });
  }
  status('apple', T < S.page + .3 ? '#fff' : INK);
  touch(195, 652, S.tapOpen); touch(290, 722, S.tapConnect); touch(290, 722, S.tapChoose); touch(330, 168, S.tapAdd, -30, 60);
  const s = seg(S.select - .15, S.select + 1.15);
  if (s > 0 && s < 1) { const q = clamp((T - S.select) / 1.05) * 12 - .5, row = clamp(Math.floor(q / 3 + .16), 0, 3), c = cell(row * 3), x = clamp((q - row * 3) / 2.4); g.save(); g.globalAlpha = seg(0, .1, s) * (1 - seg(.92, 1, s)); g.beginPath(); g.arc(c[0] + x * 238, c[1] + 6, 20, 0, 7); g.fillStyle = 'rgba(120,120,120,.5)'; g.fill(); g.lineWidth = 1.5; g.strokeStyle = '#fff'; g.stroke(); g.restore(); }
}

/* ---------- the stage ---------- */
const CAPTIONS = [
  [-1, S.phoneIn - .3, ['Nobody is', 'connected'], ['The other phone is only an outline.']],
  [S.phoneIn - .3, S.page, ['Your phone', 'becomes the code'], ['The drawing turns to face you,', 'and its screen fills with the QR code.']],
  [S.page, S.ask + .3, ['Nothing to install'], ['The iPhone opens a page in Safari.']],
  [S.ask + .3, S.solid, ['The same number', 'on both screens'], ['You check it, and you decide.']],
  [S.solid, S.tapChoose - .2, ['The outline', 'becomes real'], ['Both screens draw the other phone in,', 'at the same moment.']],
  [S.tapChoose - .2, S.send - .1, ['Pick, and they', 'lift off'], ['Photos leave the grid', 'and stack up, ready to go.']],
  [S.send - .1, S.done, ['Colour means', 'it has landed'], ['Each sheet drops onto your phone,', 'which fills up as the job goes on.', 'Example speed.']],
  [S.done, S.leave, ['The stack becomes', 'your list'], ['Every file ends up where you open it.']],
  [S.leave, 99, ['Only an outline', 'again'], ['The connection is gone.', 'Your photos stay.']],
];
const K = 1.17, AX = 812, BX = 1376, SY = 46;
function device(x, y, draw, r) {
  g.save(); g.translate(x, y); g.scale(K, K);
  g.beginPath(); g.roundRect(-9, -9, 408, 862, r + 9); g.fillStyle = INK; g.fill();
  g.beginPath(); g.roundRect(0, 0, 390, 844, r); g.clip(); draw(); g.restore();
}
function draw(ctx, t) {
  g = ctx; T = t; g.setTransform(1, 0, 0, 1, 0, 0); g.globalAlpha = 1; g.fillStyle = PALE; g.fillRect(0, 0, 1920, 1080);
  const come = arrive(seg(S.phoneIn, S.phoneIn + .9));
  if (come < 1) { g.save(); g.globalAlpha = 1 - seg(0, .5, come); g.translate(BX, SY); g.scale(K, K); line(round(-9, -9, 408, 862, 60), { w: 1.6, dash: [9, 7], close: true, ink: '#8a8a88' }); g.restore(); }
  device(AX, SY, app, 42);
  if (come > 0) device(BX + (1 - come) * 620, SY, iphone, 52);
  const eq = shown(S.ask + 1.1, S.solid + .1);
  if (eq) { const y = SY + 541 * K, a = AX + 401 * K, b = BX - 11 * K, p = pen(seg(S.ask + 1.1, S.ask + 1.6)), m = (a + b) / 2; g.globalAlpha = eq; line([[lerp(m, a, p), y], [lerp(m, b, p), y]], { w: 2, cap: 'butt' }); for (const [x, d] of [[lerp(m, a, p), 1], [lerp(m, b, p), -1]]) line([[x, y], [x + 13 * d, y - 5], [x + 13 * d, y + 5]], { fill: INK, w: 0 }); g.globalAlpha = 1; }
  for (const [a, b, title, body] of CAPTIONS) {
    const alpha = shown(a, b); if (!alpha) continue;
    const dy = (1 - arrive(seg(a, a + .6))) * 26, y = 520 - (title.length - 1) * 36 + dy;
    title.forEach((s, i) => text(s, 96, y + i * 74, { size: 68, weight: 600, track: -2.6, alpha })); body.forEach((s, i) => text(s, 98, y + title.length * 74 - 12 + i * 38, { size: 27, ink: '#444', alpha }));
  }
}
