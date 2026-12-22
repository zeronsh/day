function show(name, f) {
  let out;
  try { out = String(f()); } catch (e) { out = e.name; }
  print(name + ': ' + out);
}
function is(v, C) { return v instanceof C; }
function twice(name, v, C) { show(name, () => [is(v, C), is(v, C), is(v, C)].join()); }

class A {}
class B extends A {}
class C extends B {}
class D {}
const c = new C();
twice('chain', c, A);
twice('unrelated', c, D);
twice('object', c, Object);
twice('null prototype', Object.create(null), Object);
for (const v of [1, 1.5, NaN, 'text', Symbol(), 10n, true, null, undefined]) twice(typeof v, v, Object);
for (const v of [1, 'text', '', null, undefined, {}, Symbol(), [], Math]) twice('right ' + typeof v, c, v);
twice('arrow', c, () => 1);
twice('arrow, primitive', 1, () => 1);
twice('method', {}, { m() {} }.m);

function fixed(v) { return v instanceof A; }
show('site', () => [fixed(c), fixed(new D()), fixed(1), fixed('s'), fixed(c)].join());

function F() {}
const f = new F();
show('before reassign', () => [is(f, F), is(f, F)].join());
F.prototype = {};
show('after reassign', () => [is(f, F), is(f, F), is(new F(), F)].join());
F.prototype = 3;
show('primitive prototype', () => is(f, F));
show('primitive prototype, primitive left', () => is(1, F));
F.prototype = Object.getPrototypeOf(f);
show('restored', () => is(f, F));

function moves(make) {
  class P {}
  class Q {}
  const o = make(P);
  const seen = [];
  const at = () => seen.push(o instanceof P, o instanceof Q);
  at(); at();
  Object.setPrototypeOf(o, Q.prototype); at(); at();
  Object.setPrototypeOf(o, P.prototype); at(); at();
  Object.setPrototypeOf(P.prototype, Q.prototype); at(); at();
  Object.setPrototypeOf(P.prototype, null); at(); at();
  return seen.map(Number).join('');
}
show('moves', () => moves(P => new P()));
show('moves, many properties', () => moves(P => {
  const o = new P();
  for (let i = 0; i < 2000; i++) o['p' + i] = i;
  return o;
}));
show('moves, deleted properties', () => moves(P => {
  const o = new P();
  for (let i = 0; i < 50; i++) o['p' + i] = i;
  for (let i = 0; i < 40; i++) delete o['p' + i];
  return o;
}));
show('moves, array', () => moves(P => Object.setPrototypeOf([1, 2], P.prototype)));

show('middle of the chain', () => {
  class P {}
  class Q extends P {}
  class R extends Q {}
  const o = new R(), seen = [];
  for (let i = 0; i < 3; i++) seen.push(o instanceof P);
  Object.setPrototypeOf(Q.prototype, null);
  for (let i = 0; i < 3; i++) seen.push(o instanceof P);
  Object.setPrototypeOf(Q.prototype, P.prototype);
  for (let i = 0; i < 3; i++) seen.push(o instanceof P);
  return seen.map(Number).join('');
});

class Even { static [Symbol.hasInstance](n) { return n % 2 === 0; } }
class Sub extends Even {}
twice('own hasInstance', 2, Even);
twice('own hasInstance', 3, Even);
twice('inherited hasInstance', 4, Sub);
show('hasInstance added', () => {
  class P {}
  const o = new P(), seen = [];
  const at = () => seen.push(o instanceof P);
  at(); at();
  Object.defineProperty(P, Symbol.hasInstance, { value: () => false, configurable: true }); at(); at();
  delete P[Symbol.hasInstance]; at(); at();
  return seen.join();
});
show('hasInstance added to the parent', () => {
  class P {}
  class Q extends P {}
  const o = new Q(), seen = [];
  const at = () => seen.push(o instanceof Q);
  at(); at();
  Object.defineProperty(P, Symbol.hasInstance, { value: () => 0, configurable: true }); at(); at();
  Object.setPrototypeOf(Q, Function.prototype); at(); at();
  return seen.join();
});
show('hasInstance undefined', () => {
  function P() {}
  Object.defineProperty(P, Symbol.hasInstance, { value: undefined });
  return [is(new P(), P), is({}, P)].join();
});
show('hasInstance not callable', () => is(1, Object.defineProperty(function () {}, Symbol.hasInstance, { value: 1 })));
show('hasInstance getter', () => {
  let n = 0;
  function P() {}
  Object.defineProperty(P, Symbol.hasInstance, { get() { n++; return () => true; } });
  return [is(1, P), is(1, P), is(1, P), n].join();
});

twice('bound', c, A.bind(null));
twice('bound twice', c, A.bind(null).bind(null));
twice('bound, unrelated', c, D.bind(null));

const traps = [];
const proxied = new Proxy(c, { getPrototypeOf(o) { traps.push('left'); return D.prototype; } });
twice('proxy left', proxied, D);
twice('proxy left', proxied, A);
const behind = Object.create(proxied);
twice('proxy in the chain', behind, D);
twice('proxy in the chain', behind, A);
twice('proxy right', c, new Proxy(A, { get(o, k) { traps.push(String(k)); return o[k]; } }));
print(traps.length, traps.slice(-2).join());

show('prototype getter', () => {
  let n = 0;
  const g = Object.defineProperty((() => 1).bind(), 'x', { value: 1 });
  const h = () => 1;
  Object.defineProperty(h, 'prototype', { get() { n++; return A.prototype; } });
  return [is(c, h), is(c, h), is({}, h), n].join();
});

show('many classes', () => {
  const classes = [];
  for (let i = 0; i < 300; i++) classes.push(i % 5 ? class extends classes[i - 1] {} : class {});
  const objects = classes.map(K => new K());
  let yes = 0, wrong = 0;
  for (let round = 0; round < 3; round++) {
    for (let i = 0; i < 300; i++) {
      for (let j = 0; j < 300; j += 7) {
        const got = objects[i] instanceof classes[j];
        const want = j <= i && Math.floor(i / 5) === Math.floor(j / 5);
        if (got !== want) wrong++;
        if (got) yes++;
      }
    }
  }
  return yes + ' ' + wrong;
});

show('collected classes', () => {
  let wrong = 0;
  for (let i = 0; i < 20000; i++) {
    class P { constructor() { this['q' + i % 50] = i; } }
    class Q {}
    const o = new P();
    if (!(o instanceof P) || o instanceof Q || !(o instanceof P)) wrong++;
  }
  return wrong;
});

function changes(make, ...steps) {
  const K = make(), o = new K(), others = [class { static a = 1; }, class { static b = 1; }, Map, Error];
  const seen = [];
  const at = () => { for (let i = 0; i < 8; i++) { seen.push(+is(o, K)); is(o, others[i & 3]); } };
  at();
  for (const step of steps) { step(K); at(); }
  return seen.join('');
}
function crowded(K) {
  for (let i = 0; i < 3000; i++) K['p' + i] = i;
  for (let i = 0; i < 2000; i++) delete K['p' + i];
  return K;
}
const never = { value: () => false, configurable: true };
const plain = () => class { static x = 1; };
for (const [kind, make] of [['shared site', plain], ['shared site, dictionary', () => crowded(plain())]]) {
  show(kind + ', hasInstance', () => changes(make, K => Object.defineProperty(K, Symbol.hasInstance, never), K => delete K[Symbol.hasInstance]));
  show(kind + ', parent', () => changes(make, K => Object.setPrototypeOf(K, Object.defineProperty(class {}, Symbol.hasInstance, never)), K => Object.setPrototypeOf(K, Function.prototype)));
  show(kind + ', hasInstance on the parent', () => {
    const P = make();
    return changes(() => class extends P {}, () => Object.defineProperty(P, Symbol.hasInstance, never), () => delete P[Symbol.hasInstance]);
  });
  show(kind + ', prototype', () => changes(() => { const f = function () {}; f.y = 1; return f; }, K => { K.prototype = {}; }, K => { K.prototype = Array.prototype; }));
}
