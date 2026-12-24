const out = [];
function five(o) { o.a = 1; o.b = 2; o.c = 3; o.d = 4; o.e = 5; o.f = 6; o.g = 7; return o; }
function by(o, names) { for (let i = 0; i < names.length; i++) o[names[i]] = i; return o; }
class Fields { a = 1; b = 2; c = 3; d = 4; e = 5; f = 6; g = 7; h = 8; i = 9; }
class More extends Fields { j = 10; k = 11; l = 12; m = 13; n = 14; }
const names = ['p', 'q', 'r', 's', 't', 'u', 'v', 'w', 'x', 'y', 'z'];
for (let i = 0; i < 6; i++) out.push(JSON.stringify(five({})), JSON.stringify(by({}, names)), JSON.stringify(new Fields()), JSON.stringify(new More()));
console.log(new Set(out).size, out.slice(0, 4).join('\n'));

function put(o, v) { o.e = v; return o; }
const four = () => ({ a: 1, b: 2, c: 3, d: 4 });
for (let i = 0; i < 5; i++) console.log(JSON.stringify(put(four(), i)));
const row = four(); row[0] = 'x'; row[1] = 'y';
console.log(JSON.stringify(put(row, 9)), JSON.stringify(put(four(), 9)));
const closed = Object.preventExtensions(four());
console.log(JSON.stringify(put(closed, 9)));
(function () { 'use strict'; function p(o) { o.e = 1; } p(four()); p(four()); try { p(Object.freeze(four())); } catch (e) { console.log(e.name); } })();

let set = 0;
Object.defineProperty(Object.prototype, 'e', { configurable: true, set(v) { set += v; }, get() { return 'above'; } });
console.log(JSON.stringify(put(four(), 5)), set, put(four(), 5).e, set);
delete Object.prototype.e;
console.log(JSON.stringify(put(four(), 6)), set);
Object.defineProperty(Object.prototype, 'e', { configurable: true, value: 0, writable: false });
console.log(JSON.stringify(put(four(), 7)));
delete Object.prototype.e;
console.log(JSON.stringify(put(four(), 8)));

class Base { constructor() { this.a = 1; this.b = 2; } }
class Next extends Base { constructor() { super(); this.c = 3; this.d = 4; this.e = 5; this.f = 6; } }
const made = [];
for (let i = 0; i < 40; i++) made.push(JSON.stringify(new Next()));
console.log(new Set(made).size, made[39]);
const proto = {}; five(proto); const low = Object.create(proto); five(low); proto.h = 8;
console.log(low.h, JSON.stringify(low), JSON.stringify(proto));
const up = Object.create(null); console.log(JSON.stringify(five(up)));
function fun() {} five(fun); function fun2() {} five(fun2);
console.log(Object.keys(fun).join(), Object.keys(fun2).join(), fun2.name, fun2.length, fun2.g);
const list = five([1, 2]), empty = five([]), empty2 = five([]);
empty2.push(5); empty2[3] = 7;
console.log(Object.keys(list).join(), list.length, Object.keys(empty2).join(), empty2.length, empty.length);
const grown = five({}); for (let i = 0; i < 5; i++) grown[i] = i * i; for (let i = 0; i < 20; i++) grown['more' + i] = i;
console.log(JSON.stringify(grown));

let sum = 0;
const kept = [];
for (let i = 0; i < 60000; i++) {
  const o = by(five({}), names);
  o[0] = o;
  if (i % 97 == 0) kept.push(o);
  sum += o.e + o.z + o.t + o.g;
}
for (const o of kept) { if (o[0] !== o || o.e !== 5 || o.z !== 10 || o.p !== 0 || Object.keys(o).length !== 19) sum = NaN; }
console.log(sum, kept.length);

function Point(x) { this.x = x; this.y = 1; }
const early = []; for (let i = 0; i < 3; i++) early.push(new Point(i));
const later = []; for (let i = 0; i < 60; i++) later.push(new Point(i));
function add(o, i) { o.a = i; o.b = i + 1; o.c = i + 2; o.d = i + 3; o.e = i + 4; o.f = i + 5; return o; }
const texts = new Set(); let total = 0;
for (const o of later) texts.add(Object.keys(add(o, o.x)).join());
for (const o of early) { texts.add(Object.keys(add(o, o.x)).join()); total += o.a + o.b + o.c + o.d + o.e + o.f; }
for (const o of [...early, ...later]) total += o.a * 3 + o.d + o.f + o.y;
console.log([...texts].join(' '), total, JSON.stringify(early), JSON.stringify(later[59]));
for (const n of [1,2,3,4,5,6]) {
  const C = new Function(...['a','b','c','d','e','f'].slice(0, n), ['a','b','c','d','e','f'].slice(0, n).map(x => `this.${x} = ${x};`).join(''));
  const early = [], later = [];
  for (let i = 0; i < 4; i++) early.push(new C(1, 2, 3, 4, 5, 6));
  for (let i = 0; i < 20; i++) later.push(new C(1, 2, 3, 4, 5, 6));
  const add = new Function('o', 'o.m = 7; o.n = 8; o.p = 9; o.q = 10; o.r = 11; return o;');
  for (const o of later) add(o);
  for (const o of early) add(o);
  console.log(n, JSON.stringify(early[1]) == JSON.stringify(later[1]), JSON.stringify(early));
}
