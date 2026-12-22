const p = []; p.push(1); p.pop();
const o = Object.create(p); const a = [, 1]; Object.setPrototypeOf(a, p);
p.push(2);
console.log(a[0], o[0], [...a].join(), a.indexOf(2), a.join());
const q = []; q.push(1); q.pop(); const b = [, 1]; Object.setPrototypeOf(b, q); const w = (x) => { q.push(x); }; w(7); console.log(b[0]);
const e = {}; const c = Object.create(e); let s = ""; for (const k in c) s += k; e[3] = 1; for (const k in c) s += k; console.log(s);
const e2 = []; e2.push(1); e2.pop(); const c2 = Object.create(e2); s = ""; for (const k in c2) s += k; e2.push(1); for (const k in c2) s += k; console.log(s);
const e3 = []; const c3 = Object.create(e3); s = ""; for (const k in c3) s += k; e3.push(1); for (const k in c3) s += k; console.log(s);
const e4 = []; const c4 = Object.create(e4); s = ""; for (const k in c4) s += k; e4.unshift(1); for (const k in c4) s += k; console.log(s);
const e5 = []; const c5 = Object.create(e5); s = ""; for (const k in c5) s += k; e5.length = 3; for (const k in c5) s += k; e5[1] = 1; for (const k in c5) s += k; console.log(s);
const e6 = {}; const c6 = Object.create(e6); s = ""; for (const k in c6) s += k; Object.defineProperty(e6, 5, { get() { }, enumerable: true, configurable: true }); for (const k in c6) s += k; console.log(s);
const list = []; list.push(1); list.pop();
const holes = [, 1]; Object.setPrototypeOf(holes, list);
const add = (a, v) => a.push(v), first = (a) => a[0];
for (let i = 0; i < 100; i++) { add([1], 2); first([1]); }
add(list, 9); console.log(first(holes), [...holes].join());
const count = (o) => { let n = 0; for (const k in o) n++; return n; };
const plain = {}; for (let i = 0; i < 3; i++) count(plain);
Object.prototype[0] = 1; console.log(count(plain), count({})); delete Object.prototype[0]; console.log(count(plain), count({}));
