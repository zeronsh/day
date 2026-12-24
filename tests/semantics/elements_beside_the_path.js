const out = [];
const say = (...x) => out.push(x.map(String).join(' '));

function mapped(a, b) {
  const seen = [];
  a = 'changed';
  seen.push(arguments[0], arguments[1], arguments[2], arguments['1'], 1 in arguments, 5 in arguments);
  arguments[1] = 'written';
  seen.push(b, arguments.length);
  delete arguments[0];
  a = 'loose';
  seen.push(arguments[0], 0 in arguments);
  Object.defineProperty(arguments, 1, { get() { return 'asked'; }, configurable: true });
  seen.push(arguments[1], b);
  Array.prototype.forEach.call(arguments, (x, i) => seen.push(i + ':' + x));
  return seen;
}
say(mapped(1, 2, 3));

function fixed(a) {
  Object.freeze(arguments);
  a = 9;
  arguments[0] = 7;
  return [arguments[0], a, '0' in arguments];
}
say(fixed(1));

const frozen = Object.freeze([1, , 'x', undefined]);
say(frozen[0], frozen[1], 1 in frozen, 3 in frozen, '2' in frozen, '9' in frozen);
frozen.forEach((x, i) => say(i, x));
say(frozen.map(x => typeof x).length, frozen.concat([4]).length, frozen.indexOf(undefined), frozen.includes(undefined));
frozen[0] = 5;
say(frozen[0]);
try { (function () { 'use strict'; frozen[4] = 1; })(); } catch (e) { say(e.name); }

const like = {};
for (let i = 0; i < 40; i++) like[String(i)] = i;
like[5000] = 'far';
say(Object.keys(like).length, like['17'], like[5000], 17 in like, '41' in like, 5000 in like);
const closed = Object.preventExtensions({ 0: 'a' });
closed[0] = 'b';
closed[1] = 'c';
say(closed[0], closed[1]);

const text = 'añ' + String.fromCharCode(0x3b1) + 'z';
const cut = ('0123456789'.repeat(9)).slice(11, 60);
say(text[0], text[1], text[2], text[3], text[4], cut[0], cut[48], cut[49], ('ab' + text)[3], text['1'], text['01']);

const boxed = Object('pq');
say(boxed[0], boxed['1'], boxed[2], 1 in boxed, 2 in boxed);
boxed[2] = 'r';
boxed[0] = 'no';
say(boxed[0], boxed[2]);

const bytes = new Uint8Array(3);
bytes['1'] = 300;
bytes['7'] = 1;
bytes[-1] = 4;
say(bytes['1'], bytes[7], '2' in bytes, '3' in bytes, bytes[-1]);

const asked = [];
const watching = new Proxy([1, 2], {
  get(t, k, r) { asked.push('get ' + String(k)); return Reflect.get(t, k, r); },
  has(t, k) { asked.push('has ' + String(k)); return Reflect.has(t, k); },
  set(t, k, v, r) { asked.push('set ' + String(k)); return Reflect.set(t, k, v, r); },
});
const below = Object.create(watching);
say(watching[1], watching['0'], 1 in watching, below[1], 4 in below);
below[3] = 1;
say(asked, Object.keys(below));

const hole = [1, , 3];
const object = { length: 3, 0: 'zero' };
say(hole[1], 1 in hole, object[1], 1 in object);
Object.defineProperty(Object.prototype, 1, {
  get() { return 'above'; },
  set(v) { say('caught', v); },
  configurable: true,
});
say(hole[1], 1 in hole, object[1], 1 in object, frozen[1], 1 in frozen);
hole[1] = 'x';
object[1] = 'y';
object['1'] = 'z';
hole.forEach((x, i) => say(i, x));
Array.prototype.forEach.call(object, (x, i) => say(i, x));
(function (a) { say(arguments[1], 1 in arguments); arguments[1] = 'w'; })(0);
say(Object.keys(hole), Object.keys(object));
delete Object.prototype[1];
hole[1] = 'x';
object[1] = 'y';
say(hole, object[1], Object.keys(object));

const missing = { a: 1 };
for (const word of ['a', 'toStr', 'value', 'no']) {
  const key = word + (word === 'toStr' ? 'ing' : word === 'value' ? 'Of' : '');
  for (let i = 0; i < 3; i++) say(key, typeof missing[key], typeof (5)[key], typeof 'text'[key]);
}
function late() {}
class Later { static m() {} }
for (const f of [late, Later, () => 1, Math.max, late.bind(null), async function* g() {}]) {
  f[2] = 'two';
  f['1'] = 'one';
  say(f[2], f[1], 0 in f, Reflect.ownKeys(f).filter(k => k !== 'arguments' && k !== 'caller'));
}
console.log(out.join('\n'));
const plain = [5n, -(2n ** 200n), 0n, Symbol("s"), Symbol.iterator, 1, 1.5, true, "", "q"];
Object.prototype[1] = "shared";
for (let round = 0; round < 3; round++) console.log(plain.map((v) => [v[0], v[1], v[2], v["0"], v["1"]].map(String).join()).join(" "));
delete Object.prototype[1];
for (const v of plain) for (const k of [0, "0", 1]) if (v[k] !== undefined) console.log(String(v), k, v[k]);
for (const v of plain) { try { console.log(0 in v); } catch (e) { console.log(e.name); } console.log(Object.prototype.hasOwnProperty.call(v, 0), Object.prototype.hasOwnProperty.call(v, "0")); }
for (const v of [null, undefined]) for (const f of [() => v[0], () => v["0"], () => { v[0] = 1; }, () => { v["0"] = 1; }]) { try { f(); } catch (e) { console.log(e.message); } }
