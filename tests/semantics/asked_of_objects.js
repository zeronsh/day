const told = (f) => { try { const v = f(); return v === Object.prototype ? 'object' : v === Function.prototype ? 'function' : v === Array.prototype ? 'array' : String(v); } catch (e) { return e.name; } };
const tag = Symbol('tag'), other = Symbol('other');
const things = {
  none: undefined, nil: null, number: 5, text: 'ab', yes: true, symbol: tag,
  empty: {}, bare: Object.create(null), list: [1, 2], call: function named() {}, own: { a: 1, [tag]: 2, 7: 3 },
  above: Object.create({ a: 1, [tag]: 9 }), getter: { get a() { return 4; } },
  frozen: Object.freeze({ a: 1 }), frozenList: Object.freeze([1]), sealed: Object.seal({ a: 1 }), closed: Object.preventExtensions({ a: 1 }),
  closedEmpty: Object.preventExtensions({}), sealedEmpty: Object.seal({}),
  handmade: Object.preventExtensions(Object.defineProperty({}, 'a', { value: 1 })),
  bytes: new Uint8Array(2), noBytes: Object.freeze(new Uint8Array(0)), closedBytes: Object.preventExtensions(new Uint8Array(1)),
  proxy: new Proxy({ a: 1 }, { getPrototypeOf() { return Array.prototype; }, getOwnPropertyDescriptor(t, k) { return k === 'z' ? undefined : Reflect.getOwnPropertyDescriptor(t, k); } }),
  frozenProxy: new Proxy(Object.freeze({ a: 1 }), {}), date: new Date(0), wrapped: new String('xy'), map: new Map(),
};
const wide = {}, wideList = [], wideBare = Object.create(null);
for (let i = 0; i < 300; i++) wide['w' + i] = wideList['l' + i] = wideBare['b' + i] = i;
wide[tag] = 'here'; Object.defineProperty(wide, 'g', { get() { return this.w3; }, enumerable: true });
const under = Object.create({ up: 'above', get far() { return this.u7; } });
for (let i = 0; i < 300; i++) under['u' + i] = i;
Object.assign(things, { wide, wideList, wideBare, under, wideFrozen: Object.freeze({ ...wide }) });
const has = Object.prototype.hasOwnProperty, keys = ['a', 'b', 'w' + 7, 'l3', 'length', 'name', '7', 7, 0, tag, other, 'toString', 'up', 'u2', 'x'.repeat(3)];
let lines;
for (let turn = 0; turn < 30; turn++) {
  lines = [];
  for (const [name, o] of Object.entries(things)) {
    const out = [told(() => Object.getPrototypeOf(o)), told(() => Reflect.getPrototypeOf(o)), told(() => Object.isFrozen(o))];
    for (const key of keys) out.push(told(() => has.call(o, key))[0], told(() => Object.hasOwn(o, key))[0], told(() => o[key]).slice(0, 12));
    lines.push(name + ' ' + out.join(' '));
  }
}
console.log(lines.join('\n'));
console.log(told(() => Object.getPrototypeOf()), told(() => Object.isFrozen()), told(() => has.call()), told(() => has.call({}, undefined)), told(() => has.call({ undefined: 1 })), told(() => Object.hasOwn({ undefined: 1 })));
const read = [];
for (let turn = 0; turn < 4; turn++) {
  read.push(wide[tag], wide[other], wide.g, wide['g'], under['up'], under['far'], under['no' + turn], wideBare['b9'], wideBare['toString'], wideList['l9'], wideList['length']);
  if (turn === 0) under.up = 'own';
  if (turn === 1) { delete under.up; Object.prototype[other] = 'everywhere'; }
  if (turn === 2) { delete Object.prototype[other]; Object.setPrototypeOf(under, { up: 'changed' }); }
}
console.log(read.map(String).join(' '));
const seen = [];
function walk(o) { let s = ''; for (const k in o) s += k + ','; return s; }
const base = { z: 1 };
for (let turn = 0; turn < 6; turn++) {
  const o = turn % 2 ? { a: 1, b: 2 } : { a: 1, c: 3 };
  seen.push(walk(o), walk([1, 2]), walk('ab'), walk(null), walk(5), walk(Object.create(base, { y: { value: 1, enumerable: true } })), walk(Object.freeze({ f: 1 })));
  let s = '';
  for (const k in o) { s += k; if (k === 'a') { delete o.b; o.d = 4; for (const j in o) s += '(' + j + ')'; } }
  seen.push(s);
  if (turn === 2) Object.prototype.shown = 1;
  if (turn === 3) delete Object.prototype.shown;
}
console.log(seen.join(' '));
const many = [];
for (let i = 0; i < 200; i++) many.push({ ['m' + i]: 1, n: i });
let sum = 0;
for (let turn = 0; turn < 200; turn++) for (const o of many) for (const k in o) sum += k.length;
console.log(sum);
