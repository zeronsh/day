const show = (...a) => console.log(...a.map(x => typeof x === 'string' ? x : JSON.stringify(x)));
const twice = f => { f(); f(); return f(); };

for (const lengths of [[0, 1], [1, 15], [15, 1], [16, 16], [16, 17], [17, 3], [8, 8], [40, 9]]) {
  const [a, b] = lengths.map((n, i) => 'abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJ'.slice(i, i + n));
  const sum = a + b, text = `${a}${b}`, mixed = `${a}-${b}`;
  show(sum, sum.length, sum === text, mixed, [...text].length);
}
for (const n of [0, 7, 9, 10, 99, 100, 255, 256, 12345678, 2147483647, -1, -10, -2147483648, 2147483648, 1.5, -0, NaN])
  show(`${n}`, `<${n}>`, `${n}${n}`, `${n}`.length, typeof `${n}`, `${n}` === String(n));
show(`${'é'}${1}`, `${'ж'}${12}${'é'}`, `${'ж'.repeat(20)}${-5}`.length, `${1}${2}${'x'.repeat(1100)}`.length, `${''}${''}`, `${''}${'z'}`);
show(`${{ toString() { return 5; } }}|${[1, 2]}|${null}|${undefined}|${true}`);
try { `${Symbol('s')}`; } catch (e) { show(e.name); }

const describe = d => { const o = {}; Object.defineProperty(o, 'p', d); return Object.getOwnPropertyDescriptor(o, 'p'); };
show(twice(() => describe({ value: 1 })), describe({ value: 2, writable: 1, enumerable: '' }), describe({}));
show(Object.keys(describe({ get() { return 1; }, configurable: true })));
Object.prototype.enumerable = true;
show(describe({ value: 3 }));
delete Object.prototype.enumerable;
show(describe({ value: 4 }));
Object.defineProperty(Object.prototype, 'writable', { get() { return this.w; }, configurable: true });
show(describe({ value: 5, w: true }), describe({ value: 6 }));
delete Object.prototype.writable;
show(describe({ value: 7 }), describe(Object.create({ value: 8, configurable: true })), describe(Object.create(null)));
for (const bad of [{ get: 1 }, { set: 1 }, { get: 1, set: 1 }, { get() {}, value: 1 }, { set: undefined, writable: true }, 1])
  try { describe(bad); show('no error'); } catch (e) { show(e.name, e.message.split('.')[0]); }
const order = [];
const spy = names => new Proxy({}, { has(t, k) { order.push('has ' + k); return names.includes(k); }, get(t, k) { order.push('get ' + k); return k === 'get' ? 1 : undefined; } });
try { describe(spy(['enumerable', 'get', 'set'])); } catch (e) { show(e.name, order); }

const joined = () => [[1, 2], [3]].toString() + [4].concat([5], 6).length;
show(twice(joined));
const { join } = Array.prototype;
Array.prototype.join = function () { return 'J' + this.length; };
show(joined());
Array.prototype.join = join;
show(joined());
Array.prototype[Symbol.isConcatSpreadable] = false;
show(joined());
delete Array.prototype[Symbol.isConcatSpreadable];
Object.prototype[Symbol.isConcatSpreadable] = false;
show(joined());
delete Object.prototype[Symbol.isConcatSpreadable];
show(joined());

const letters = () => [...'aé😀'].join('.') + Array.from('xy').length + new Set('hello').size;
show(twice(letters));
const iterate = String.prototype[Symbol.iterator];
String.prototype[Symbol.iterator] = function* () { yield 'q'; };
show(letters());
String.prototype[Symbol.iterator] = iterate;
show(letters());

const unique = a => [...new Set(a)].length + ':' + new Map(a.map(x => [x, x])).size;
show([0, 4, 5, 8, 9, 63, 64, 65, 300].map(n => unique(Array.from({ length: n }, (_, i) => i)) + unique(Array(n).fill(n)) + unique(Array.from({ length: n }, (_, i) => 'k' + i % 7))));
const { add } = Set.prototype;
Set.prototype.add = function (x) { return add.call(this, x * 2); };
show([...new Set([1, 2, 3])]);
Set.prototype.add = add;
show([...new Set([1, 2, 3])], [...new Set([1, , 3])].length);
class Named extends Set { get size() { return 'n' + super.size; } }
show(new Named([1, 1, 2]).size, new Named().size);

const source = { a: 1, b: 'two', c: null, d: [4], e: 5, f: 6, g: 7, h: 8, i: 9 };
const copy = twice(() => Object.assign({}, source));
copy.z = 1;
source.a = 2;
show(copy, Object.keys(copy).length, Object.assign({}, source, { a: 3, y: 4 }), Object.assign({ x: 1, a: 0 }, source));
Object.defineProperty(source, 'hidden', { value: 1 });
show(Object.assign({}, source), Object.assign({ __proto__: null }, { q: 1 }), Object.assign({}, { ['__proto__']: null }) instanceof Object);
let seen = 0;
Object.defineProperty(Object.prototype, 'b', { set(v) { seen = v; }, configurable: true });
show(Object.keys(Object.assign({}, { a: 1, b: 2 })), seen);
delete Object.prototype.b;
show(Object.keys(Object.assign({}, { a: 1, b: 2 })));

const sym = Symbol('k');
const mixed = { b: 1, 2: 1, [sym]: 1, a: 1, 1: 1 };
show(Reflect.ownKeys(mixed).map(String), Object.getOwnPropertyNames(mixed), Object.getOwnPropertySymbols(mixed).length);
delete mixed.b;
show(Reflect.ownKeys(mixed).map(String), Object.getOwnPropertyNames([1, 2]), Object.getOwnPropertyNames('ab'), Object.getOwnPropertyNames((a) => a));

const long = 'x'.repeat(200);
show([15, 16, 17, 31, 32, 33, 63, 64, 65, 129, 200].map(n => {
  const s = long.slice(0, n), at = i => s.slice(0, i) + 'y' + s.slice(i + 1);
  return [s === 'x'.repeat(n), at(0) === s, at(n - 1) === s, at(n >> 1) === s, at(n - 1) > s, at(0) < s, s < s + 'a'].map(Number).join('');
}));
