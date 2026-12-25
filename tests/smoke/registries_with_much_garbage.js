const p = typeof print === "function" ? print : console.log;
let s = 3; const rnd = (n) => { s = (Math.imul(s, 1103515245) + 12345) >>> 0; return Math.floor((s >>> 8) / 16777216 * n); };
const told = new Map(); let bad = 0; const fail = (...a) => { if (bad++ < 5) p("BAD", ...a.map(String)); };
const regs = [0, 1, 2].map((r) => new FinalizationRegistry((h) => { if (h.r !== r) fail("registry"); told.set(h, (told.get(h) || 0) + 1); if (h.id % 17 === 0) { regs[r].register({}, { id: 1e6 + h.id, r, late: true }); } }));
const cells = [], alive = [];
const tokens = Array.from({ length: 12 }, (_, i) => i % 3 ? { t: i } : Symbol("t" + i));
let id = 0, gone = 0;
function step() {
  const q = rnd(10), r = rnd(3), t = tokens[rnd(12)];
  if (q < 6) { const o = q === 5 ? Symbol("k") : { id }; const h = { id: id++, r, t: rnd(4) ? t : null, out: false, kept: rnd(8) === 0 }; if (h.kept) alive.push([o, h]); if (h.t) regs[r].register(o, h, h.t); else regs[r].register(o, h); cells.push(h); }
  else if (q === 6) { let n = 0; for (const h of cells) if (h.r === r && h.t === t && !h.out) { if (!told.has(h)) n++; h.out = true; } const was = regs[r].unregister(t); if (n === 0 && was) { fail("unregister", was, n); } gone += was; }
  else if (q === 7 && alive.length > 20) alive.splice(rnd(alive.length), 5).forEach(([, h]) => { h.kept = false; });
  else { for (let i = 0; i < 40; i++) ({ i, x: [i] }); }
}
let turns = 0;
function turn() {
  for (let i = 0; i < 60; i++) step();
  for (const [h, n] of told) { if (n !== 1) fail("twice", h.id, n); if (h.kept) fail("alive told", h.id); }
  if (turns++ < 60) setTimeout(turn, 0); else { for (const h of cells) if (h.out && told.has(h) && h.toldBefore === undefined) h.toldBefore = 1; p(bad ? "failed" : "fine", cells.length === id, FEW ? "" : told.size > 100, gone > 0); }
}
const held = []; const refs = Array.from({ length: 50 }, (_, i) => { const o = i % 5 ? { i } : Symbol("r" + i); if (i % 4 === 0) held.push(o); return [new WeakRef(o), i, i % 4 === 0]; });
const FEW = false;
const wm = new WeakMap(), ws = new WeakSet(), keep = [];
for (let i = 0; i < 400; i++) { const k = i % 9 ? { i } : Symbol("w" + i); wm.set(k, { v: i, k: i % 2 ? k : null }); ws.add(k); if (i % 3 === 0) keep.push([k, i]); }
setTimeout(function check() { for (const [k, i] of keep) { if (wm.get(k)?.v !== i || !ws.has(k)) fail("weak map", i); } for (const [r, i, k] of refs) { const o = r.deref(); if (k && o === undefined) fail("ref", i); if (o && typeof o === "object" && o.i !== i) fail("ref wrong", i); } if (turns < 60) setTimeout(check, 0); }, 0);
turn();
for (const f of [() => regs[0].register(1, 2), () => { const o = {}; regs[0].register(o, o); }, () => regs[0].register({}, 1, 5), () => regs[0].unregister(5), () => regs[0].unregister(Symbol.for("x")), () => new WeakRef(Symbol.for("x")), () => wm.set(1, 1), () => regs[0].register(Symbol.for("q"), 1), () => regs[0].unregister({}), () => new FinalizationRegistry(5), () => FinalizationRegistry(p)]) { try { p(String(f())); } catch (e) { p(e.name); } }
