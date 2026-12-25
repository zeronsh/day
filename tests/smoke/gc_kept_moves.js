const node = d => d ? { l: node(d - 1), r: node(d - 1), d } : null;
const count = t => t ? 1 + count(t.l) + count(t.r) : 0;
globalThis.graph = [...Array(12)].map(() => node(12));
const refs = [];
for (let i = 0; i < 70000; i++) {
  const o = { i, of: { i } };
  const w = new WeakRef(o);
  if (i % 50 === 0) refs.push(w);
  graph[i % 12].last = [i, { i }];
}
let bad = 0;
refs.forEach((w, i) => { const o = w.deref(); if (!o || o.i !== i * 50 || o.of.i !== o.i) bad++; });
console.log(refs.length, bad, graph.reduce((n, t) => n + count(t), 0));
