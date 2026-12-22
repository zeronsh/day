let seed = 12345;
const rnd = (n) => { seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff; return (seed >>> 8) % n; };
const same = (a, b) => a === b || (a !== a && b !== b);
const show = (v) => typeof v === "bigint" ? v + "n" : typeof v === "string" ? JSON.stringify(v) : Object.is(v, -0) ? "-0" : typeof v === "object" && v !== null ? "obj" + v.id : String(v);

class Model {
  constructor() { this.keys = []; this.vals = []; this.live = []; }
  find(k) { for (let i = 0; i < this.keys.length; i++) if (this.live[i] && same(this.keys[i], k)) return i; return -1; }
  set(k, v) { const i = this.find(k); if (i >= 0) this.vals[i] = v; else { this.keys.push(Object.is(k, -0) ? 0 : k); this.vals.push(v); this.live.push(true); } }
  delete(k) { const i = this.find(k); if (i < 0) return false; this.live[i] = false; return true; }
  clear() { this.live.fill(false); }
  size() { return this.live.filter((x) => x).length; }
}

function randomKeys(n) {
  const pool = [undefined, null, true, false, NaN, 0, -0, 1.5, -1.5, "", "0", 2 ** 31, 2 ** 40, 1e300, Infinity];
  for (let i = 0; i < n; i++) {
    switch (rnd(6)) {
      case 0: pool.push(rnd(100) - 50); break;
      case 1: pool.push("k" + rnd(60)); break;
      case 2: pool.push(["\u0100", "\u4e00x"][rnd(2)] + rnd(20)); break;
      case 3: pool.push({ id: i }); break;
      case 4: pool.push(BigInt(rnd(40) - 20) * 10n ** BigInt(rnd(2) * 30)); break;
      case 5: pool.push(rnd(1000) / 8); break;
    }
  }
  return pool;
}

let failures = 0;
const check = (ok, what) => { if (!ok && failures++ < 10) console.log("mismatch", what); };
for (let round = 0; round < 30; round++) {
  const pool = randomKeys(5 + rnd(120)), map = new Map(), set = new Set(), model = new Model(), iters = [];
  const deletes = 20 + rnd(40);
  for (let step = 0; step < 600; step++) {
    const k = pool[rnd(pool.length)], op = rnd(100);
    if (op < 35) { check(map.set(k, step) === map && set.add(k) === set, "set"); model.set(k, step); }
    else if (op < 35 + deletes / 2) { const d = model.delete(k); check(map.delete(k) === d && set.delete(k) === d, "delete"); }
    else if (op < 80) { const i = model.find(k); check(map.has(k) === i >= 0 && set.has(k) === i >= 0 && map.get(k) === (i >= 0 ? model.vals[i] : undefined), "get " + show(k)); }
    else if (op < 84 && iters.length < 5) iters.push({ m: map.entries(), s: set.values(), at: 0 });
    else if (op < 99 && iters.length) {
      const j = rnd(iters.length), it = iters[j];
      for (let n = rnd(12); n >= 0; n--) {
        while (it.at < model.keys.length && !model.live[it.at]) it.at++;
        const a = it.m.next(), b = it.s.next();
        if (it.at === model.keys.length) { check(a.done && b.done && it.m.next().done, "done"); iters.splice(j, 1); break; }
        check(!a.done && !b.done && same(a.value[0], model.keys[it.at]) && a.value[1] === model.vals[it.at] && same(b.value, model.keys[it.at]), "order");
        it.at++;
      }
    } else if (op === 99 && rnd(5) === 0) { map.clear(); set.clear(); model.clear(); }
    check(map.size === model.size() && set.size === map.size, "size");
  }
}
console.log("model mismatches", failures);

const tryIt = (f) => { try { return show(f()); } catch (e) { return e.name; } };
console.log(tryIt(() => Map()), tryIt(() => new Map(5)), tryIt(() => new Map([1])), tryIt(() => new Set(null).size), tryIt(() => Map.prototype.size));
console.log(tryIt(() => Map.prototype.get.call(new Set(), 1)), tryIt(() => Set.prototype.add.call(new WeakSet(), 1)), tryIt(() => new Map().entries().next.call({})));
console.log(Object.is([...new Set([-0])][0], 0), Object.is([...new Map([[-0, 1]]).keys()][0], 0), new Set([0.5 + 0.5]).has(1), new Set([1]).has(1.5 - 0.5));
console.log(new Set(["ab"]).has("a" + String.fromCharCode(98)), new Set(["\u0100a".slice(1)]).has("a"), new Map([["12", 1]]).get(12), new Set([10n]).has(BigInt("10")), new Set([10n]).has(10));

{
  const log = [], m = new Map([[1, "a"], [2, "b"], [3, "c"]]);
  m.forEach(function (v, k, self) { log.push(k + v, self === m, this.t); if (v === "a") { m.delete(1); m.set(1, "again"); } }, { t: 7 });
  console.log(log.join());
  const s = new Set([1, 2, 3]), seen = [];
  for (const x of s) { seen.push(x); if (x < 40) { s.delete(x); s.add(x + 10); } }
  console.log(seen.join());
  const c = new Set([1, 2, 3]), after = [];
  for (const x of c) { after.push(x); if (x === 2) { c.clear(); for (let i = 5; i < 25; i++) c.add(i); } }
  console.log(after.join());
  const it = new Set([1])[Symbol.iterator](); it.next(); console.log(it.next().done, it.next().done, Object.prototype.toString.call(it));
}

{
  let closed = 0;
  const source = (items) => ({ [Symbol.iterator]() { let i = 0; return { next: () => ({ done: i >= items.length, value: items[i++] }), return() { closed++; return {}; } }; } });
  console.log(tryIt(() => new Map(source([[1, 2], 3]))), closed);
  const add = Set.prototype.add; let calls = 0;
  Set.prototype.add = function (v) { calls++; return add.call(this, v * 2); };
  console.log([...new Set([1, 2])].join(), calls);
  Set.prototype.add = add;
  class Counted extends Map { set(k, v) { return super.set(k, v + 1); } }
  const m = new Counted([["a", 1]]); console.log(m.get("a"), m instanceof Counted, m.size, Map[Symbol.species] === Map);
}

{
  const S = (...x) => new Set(x), j = (s) => "[" + [...s] + "]";
  const a = S(1, 2, 3, 4), b = S(3, 4, 5);
  console.log(j(a.union(b)), j(a.intersection(b)), j(a.difference(b)), j(a.symmetricDifference(b)), a.isSubsetOf(b), S(3).isSubsetOf(b), a.isSupersetOf(S(1, 4)), a.isDisjointFrom(b), a.isDisjointFrom(S(9)));
  const trace = [], like = { get size() { trace.push("size"); return 2.7; }, get has() { trace.push("has"); return (x) => { trace.push("has " + x); return x === 2; }; }, get keys() { trace.push("keys"); return function* () { trace.push("iterate"); yield 2; yield -0; }; } };
  console.log(j(S(1, 2, 3).intersection(like)), j(S(1, 2).difference(like)), j(S(0).union(like)), S(1, 2, 0, 3).isSupersetOf(like), trace.join());
  console.log(tryIt(() => S(1).union([1])), tryIt(() => S(1).union({ size: NaN })), tryIt(() => S(1).union({ size: -1, has() {}, keys() {} })), tryIt(() => S(1).union(new Map([[7, 8]])).has(7)));
  const x = S(1, 2, 3); console.log(j(x.intersection({ size: 9, has(v) { if (v === 1) { x.delete(2); x.add(4); } return true; }, keys() {} })));
}

{
  const g = Map.groupBy([1, 2, 3, 4, -0], (x, i) => i === 4 ? x : x % 2 ? "odd" : "even");
  console.log([...g].map(([k, v]) => show(k) + ":" + v).join(" "), JSON.stringify(Object.groupBy("abca", (c) => c)));
  const k = {}, wm = new WeakMap([[k, 1]]), sym = Symbol("s"), ws = new WeakSet([k, sym]);
  console.log(wm.get(k), wm.get(1), wm.get("x"), wm.has(sym), ws.has(sym), wm.delete(k), wm.has(k), wm.delete(5), tryIt(() => wm.set(Symbol.for("r"), 1)), tryIt(() => ws.add(1)), tryIt(() => new WeakRef(1)));
  const fr = new FinalizationRegistry(() => {}); console.log(tryIt(() => fr.register(k, k)), fr.register(k, 1, k), fr.register(k, 2, k), fr.unregister(k), fr.unregister(k), tryIt(() => fr.unregister(1)), tryIt(() => new FinalizationRegistry()));
}

{
  const wm = new WeakMap(), keys = [];
  for (let i = 0; i < 100000; i++) { const o = { i }; wm.set(o, { o, i }); if (i % 1000 === 0) keys.push(o); }
  console.log(keys.every((o) => wm.get(o).i === o.i && wm.get(o).o === o), keys.length);
  const big = new Map(); for (let i = 0; i < 200000; i++) big.set(i % 3 ? "s" + i : i, [i]);
  let sum = 0; for (const [k, v] of big) sum += v[0]; for (let i = 0; i < 200000; i++) if (i % 7) big.delete(i % 3 ? "s" + i : i);
  console.log(sum, big.size, big.get(21)[0], big.get("s7")[0], [...big.keys()].slice(0, 4).join());
}

{
  class Doubling extends Map { set(k, v) { return super.set(k, v * 2); } get(k) { const m = "get"; return super[m](k); } }
  console.log(new Doubling([["a", 21]]).get("a"));
  const none = new Map(), it = none.entries(); let sink = []; for (let i = 0; i < 300000; i++) sink = [sink.length, i];
  none.set(1, 2); console.log(it.next().value.join());
}
