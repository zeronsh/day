function store(o, i, v) { o[i] = v; return o; }
function strict(o, i, v) { 'use strict'; o[i] = v; return o; }
const show = o => JSON.stringify(o) + ' ' + Object.keys(o).join() + (Array.isArray(o) ? ' ' + o.length : '');
function rounds(told) {
  for (let r = 0; r < 3; r++) {
    const o = {}; for (let i = 0; i < 40; i++) store(o, i, i);
    const p = { a: 1 }; for (let i = 0; i < 20; i++) store(p, i * 2, i); for (let i = 19; i >= 0; i--) store(p, i, -i);
    const h = new Array(30); for (let i = 29; i >= 0; i--) store(h, i, i); store(h, 30, 'end');
    const s = [1, , 3]; store(s, 1, 'filled');
    console.log(told, show(o), show(p), show(h), show(s));
  }
}
rounds('bare');
class Rows extends Array {} Rows.prototype[2] = 'row two';
const rows = new Rows(4); console.log(rows[2], rows[1]);
rounds('indexed');
for (let r = 0; r < 3; r++) { const w = new Rows(4); for (let i = 0; i < 4; i++) store(w, i, i); console.log(show(w)); }
let seen = [];
const watched = Object.create({ set 1(v) { seen.push(v); }, get 1() { return 'read'; } });
const only = Object.create(Object.freeze(['x', 'y', 'z']));
for (let r = 0; r < 3; r++) { store(watched, 0, r); store(watched, 1, r); store(watched, 2, r); store(only, 0, 1); store(only, 1, 1); try { strict(only, 0, 1); } catch (e) { seen.push(e.name); } }
console.log(show(watched), seen.join(), show(only), only[0]);
const closed = Object.preventExtensions({ 0: 'a' }), sealed = Object.seal([1, 2]), fixed = [1, 2];
Object.defineProperty(fixed, 'length', { writable: false });
for (let r = 0; r < 3; r++) for (const c of [closed, sealed, fixed]) { store(c, 0, r); store(c, 1, r); store(c, 2, r); store(c, 3, r); try { strict(c, 2, r); } catch (e) { seen.push(e.name); } }
console.log(show(closed), show(sealed), show(fixed), seen.length);
const args = (function () { return arguments; })(1, 2); store(args, 2, 3); store(args, 0, 9); console.log(Object.keys(args).join(), args.length, args[0], args[2]);
const text = new String('ab'); store(text, 0, 'z'); store(text, 2, 'c'); console.log(Object.keys(text).join(), text[0], text[2]);
store(o => o, 0, 1); console.log(store(function () {}, 0, 5)[0], store(function () {}, -1, 6)[-1]);

function named(n) { const f = function (a, b) {}; f.one = 1; f.two = 2; f.three = 3; f.four = 4; f.five = 5; f.six = 6; f.n = n; return f; }
const told = new Set();
for (let i = 0; i < 50; i++) { const f = named(0); told.add(Object.getOwnPropertyNames(f).filter(x => x != 'arguments' && x != 'caller').join() + f.length + f.name + f.six + typeof f.prototype); }
console.log(told.size, [...told][0]);
for (let i = 0; i < 4; i++) { const f = function was() {}; f.name = 'x'; f.length = 9; f.prototype = 3; f.extra = i; console.log(f.name, f.length, f.prototype, f.extra); }
for (let i = 0; i < 4; i++) { const f = () => 1; f.prototype = i; f.a = i; class K { static a = i; static b = 2; static c = 3; static d = 4; static name = 'own' + i; } console.log(Object.keys(f).join(), f.prototype, K.a, K.d, K.name, K.length); }
const frozen = Object.freeze(function () {}); frozen.a = 1; console.log(frozen.a);

function wide(n) { const o = {}; for (let i = 0; i < n; i++) o['w' + i] = i; return o; }
function eighteen() { const o = {}; o.a = 1; o.b = 2; o.c = 3; o.d = 4; o.e = 5; o.f = 6; o.g = 7; o.h = 8; o.i = 9; o.j = 10; o.k = 11; o.l = 12; o.m = 13; o.n = 14; o.o = 15; o.p = 16; o.q = 17; o.r = 18; return o; }
const many = new Set();
for (let i = 0; i < 200; i++) { const o = eighteen(); if (i % 3 == 0) { o[0] = o.r; o[1] = i; } many.add(JSON.stringify(o).replace(/"1":\d+/, '')); const w = wide(33); if (w.w32 !== 32 || w.w9 !== 9 || Object.keys(w).length !== 33) console.log('lost'); }
console.log(many.size, [...many].join(' '));
let hooked = 0;
const list = []; for (let i = 0; i < 20000; i++) { const o = eighteen(); o[0] = { i }; if (i % 50 == 0) list.push(o); if (i == 10000) Object.defineProperty(Object.prototype, 'j', { set(v) { hooked++; }, configurable: true }); if (i == 10010) delete Object.prototype.j; }
console.log(hooked, list.every((o, n) => o.r === 18 && o.e === 5 && o[0].i === n * 50 && 'j' in o));
