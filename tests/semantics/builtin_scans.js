const show = (...a) => console.log(...a.map(x => typeof x === 'string' ? x : JSON.stringify(x)));

const slowLast = (h, p, from) => {
  for (let i = Math.min(from, h.length - p.length); i >= 0; i--) {
    let k = 0;
    while (k < p.length && h[i + k] === p[k]) k++;
    if (k === p.length) return i;
  }
  return -1;
};
let wrong = 0, checks = 0;
for (const fill of ['a', 'ж'])
  for (const p of ['x', 'xy', 'xyx', 'ж', 'aж', 'жa', 'я', 'aa', ''])
    for (const n of [0, 1, 7, 8, 9, 15, 16, 17, 31, 33, 70])
      for (const at of [0, 1, 7, 8, 15, 16, 40]) {
        const h = fill.repeat(n).slice(0, at) + p + fill.repeat(n).slice(at);
        for (const from of [0, 1, 8, 15, 16, 17, h.length - 1, h.length, h.length + 5]) {
          checks++;
          if (h.lastIndexOf(p, from) !== slowLast(h, p, Math.max(0, from))) wrong++;
        }
      }
show(wrong, checks, 'abc'.lastIndexOf('c', -5), 'abca'.lastIndexOf('a', NaN), 'xxabxxab'.lastIndexOf('ab', 5));

const mapped = (s, f) => { let r = ''; for (const c of s) r += c[f](); return r; };
const letters = 'ЖУК и КОТ, é É ß İ ǅ Ω ΑΣ ΑΣΑ KÅ 𐐀𐐨 Ÿ ÿ µ ŉ';
for (let i = 0; i < 20; i++) {
  const s = ' '.repeat(i) + letters + 'Ж'.repeat(i) + 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.slice(0, i + 6);
  if (s.toUpperCase() !== mapped(s, 'toUpperCase')) wrong++;
  if (s.replaceAll('Σ', 'S').toLowerCase() !== mapped(s.replaceAll('Σ', 'S'), 'toLowerCase')) wrong++;
}
show(wrong, letters.toLowerCase(), letters.toUpperCase(), 'KKK'.toLowerCase() === 'kkk', 'KKK'.toLowerCase().length);
show(decodeURIComponent('%D0%96a%20%F0%9F%98%80%41b%C3%A9'), decodeURI('%3Fa%3f%41'), decodeURIComponent('%41%42%43'));

const s = new Set([1, 'two', 3]);
s.delete(1);
const all = () => [[...s], Array.from(s), [0, ...s, 9], [...new Set()], Array.from(s, x => x + '!')];
show(all());
const values = Set.prototype[Symbol.iterator];
const inner = Object.getPrototypeOf(new Set().values());
const { next } = inner;
let calls = 0;
inner.next = function () { calls++; return next.call(this); };
show(all(), calls);
inner.next = next;
let gets = 0;
Object.defineProperty(inner, 'next', { get() { gets++; return next; }, configurable: true });
show(all(), gets);
Object.defineProperty(inner, 'next', { value: next, writable: true, configurable: true });
Set.prototype[Symbol.iterator] = function* () { yield 'own'; };
show(all());
Set.prototype[Symbol.iterator] = values;
s[Symbol.iterator] = function* () { yield 'instance'; };
show(all());
delete s[Symbol.iterator];
show(all());
class Kept extends Set { *[Symbol.iterator]() { yield 'sub'; } }
class Plain extends Set {}
show([...new Kept([1])], [...new Plain([1, 2, 2])]);

const big = {};
for (let i = 0; i < 300; i++) big['k' + i] = i;
for (let i = 0; i < 300; i += 3) delete big['k' + i];
big.late = { toJSON() { delete big.last; big.swapped = 2; return 'x'; } };
big.swapped = 1;
big.last = 3;
Object.defineProperty(big, 'k1', { get() { return 'got'; }, enumerable: true });
Object.defineProperty(big, 'k2', { enumerable: false });
const text = JSON.stringify(big);
show(text.length, text.slice(0, 40), text.slice(-40), JSON.stringify({ b: 1, a: { a: 2, b: 3 } }, ['a', 'b']));
