let bad = 0, n = 0;
const protos = Array.from({length: 40}, (_, i) => ({ ['p' + i]: i, shared: i, get acc() { return this.own + i } }));
const objs = protos.map((p, i) => { const o = Object.create(p); o['w' + i] = 1; o.own = i; return o; });
const get = o => o.shared, acc = o => o.acc, add = (o, v) => { o.fresh = v; return o.fresh };
class A {} class B extends A {}
const isA = v => v instanceof A;
const inst = new B;
function round(k) {
  for (let i = 0; i < 40; i++) {
    for (let j = 0; j < 3; j++) if (get(objs[i]) !== protos[i].shared) bad++;
    if (acc(objs[i]) !== 2 * i) bad++;
    const c = Object.create(protos[i]); if (add(c, k) !== k) bad++;
    n++;
  }
  if (!isA(inst)) bad++;
  let s = 0; for (const v of [1, 2, 3]) s += v; if (s !== 6) bad++;
  if (JSON.stringify([objs[3], [1]]) !== '[{"w3":1,"own":3},[1]]') bad++;
}
for (let k = 0; k < 900; k++) {
  round(k);
  const p = protos[k % 40]; for (let j = 0; j < 40; j++) if (k > 40 && get(objs[j]) !== protos[j].shared) bad++;
  delete p['q' + (k - 40)]; p['q' + k] = k; p.shared = k;
}
console.log(n, bad);
