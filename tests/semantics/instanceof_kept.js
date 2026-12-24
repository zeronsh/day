function chain(n, top) { let p = top; for (let i = 0; i < n; i++) p = Object.create(p); return p; }
function is(o, C) { return o instanceof C; }
function A() {} function B() {} function C() {}
const out = [];
const far = chain(6, A.prototype);
const o = Object.create(far);
for (let i = 0; i < 5; i++) out.push(is(o, A), is(o, B));
console.log(out.join());

const d = Object.create(far);
for (let i = 0; i < 200; i++) d['k' + i] = i;
for (let i = 0; i < 150; i++) delete d['k' + i];
const seen = [];
for (let i = 0; i < 4; i++) seen.push(is(d, A), is(d, B));
Object.setPrototypeOf(d, chain(6, B.prototype));
for (let i = 0; i < 4; i++) seen.push(is(d, A), is(d, B));
Object.setPrototypeOf(d, null);
seen.push(is(d, A), is(d, B));
Object.setPrototypeOf(d, far);
seen.push(is(d, A), is(d, B));
console.log(seen.join());

const middle = chain(3, A.prototype);
const low = Object.create(chain(3, middle));
const turned = [];
for (let i = 0; i < 4; i++) turned.push(is(low, A), is(low, C));
Object.setPrototypeOf(middle, C.prototype);
for (let i = 0; i < 4; i++) turned.push(is(low, A), is(low, C));
Object.setPrototypeOf(middle, A.prototype);
turned.push(is(low, A), is(low, C));
console.log(turned.join());

const big = chain(3, A.prototype);
for (let i = 0; i < 200; i++) big['q' + i] = i;
for (let i = 0; i < 199; i++) delete big['q' + i];
const under = chain(3, big), dict = [];
for (let i = 0; i < 3; i++) dict.push(is(under, A), is(under, C));
Object.setPrototypeOf(big, C.prototype);
for (let i = 0; i < 3; i++) dict.push(is(under, A), is(under, C));
console.log(dict.join());

const fresh = [];
for (let i = 0; i < 3; i++) fresh.push(is(o, B));
B.prototype = far;
for (let i = 0; i < 3; i++) fresh.push(is(o, B));
B.prototype = {};
fresh.push(is(o, B));
B.prototype = 7;
try { is(o, B); } catch (e) { fresh.push(e.constructor.name); }
fresh.push(is(1, B));
console.log(fresh.join());

let asked = 0;
const proxy = new Proxy(chain(2, A.prototype), { getPrototypeOf(t) { asked++; return Object.getPrototypeOf(t); } });
const behind = chain(4, proxy), past = [];
for (let i = 0; i < 4; i++) past.push(is(behind, A), is(behind, C), is(proxy, A));
console.log(past.join(), asked);

class H { static [Symbol.hasInstance](v) { return v === 5; } }
console.log(is(5, H), is(o, H), is(o, A), is(o, A.bind()), is(null, A));

let wrong = 0;
for (let round = 0; round < 400; round++) {
  const own = chain(4, {});
  const it = Object.create(own);
  for (let i = 0; i < 12; i++) {
    function T() {}
    if (is(it, T) || is(o, T)) wrong++;
    if (i % 3 == 0) { T.prototype = Object.getPrototypeOf(Object.getPrototypeOf(own)); if (!is(it, T) || is(o, T)) wrong++; }
  }
  if (round % 50 == 0 && typeof gc == 'function') gc();
}
const junk = [];
for (let i = 0; i < 60000; i++) { junk[i % 1000] = { a: [i], b: {} }; if (i % 100 == 0) { const T = function () {}; if (is(o, T) || !is(o, A)) wrong++; } }
console.log(wrong);
