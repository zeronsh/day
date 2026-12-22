void function () {
  "use strict";
  let seed = 0;
  const own = Reflect.ownKeys, describe = Reflect.getOwnPropertyDescriptor, define = Reflect.defineProperty, apply = Reflect.apply, construct = Reflect.construct;
  const reflect = { ...Object.getOwnPropertyDescriptors(Reflect) };
  const collect = gc, protoOf = Reflect.getPrototypeOf;
  const random = (n) => {
    seed = (Math.imul(seed, 1664525) + 1013904223) | 0;
    return ((seed >>> 8) % n) | 0;
  };
  const pick = (list) => list[random(list.length)];
  const functions = [], seen = new Set([gc, globalThis.fuzzilli, console, globalThis.print, Atomics.wait]);
  const walk = (o, depth, holder) => {
    if ((typeof o !== "object" && typeof o !== "function") || o === null || seen.has(o) || depth > 5) return;
    seen.add(o);
    if (typeof o === "function") functions.push([o, holder]);
    for (const k of own(o)) {
      const d = describe(o, k);
      for (const v of [d.value, d.get, d.set]) walk(v, depth + 1, o);
    }
    walk(protoOf(o), depth + 1);
  };
  walk(globalThis, 0);
  for (const o of [[][Symbol.iterator](), new Map().entries(), new Set().values(), ""[Symbol.iterator](), "".matchAll(/a/g), (function* () {})(), (async function* () {})(), async () => {}, [1].values().map((x) => x), Iterator.from({ next() {} }), arguments]) walk(o, 0);
  let depth = 0, budget = 400;
  const pool = [];
  const numbers = [0, -0, 1, 2, 3, 5, 7, 8, 16, 31, 64, 100, -1, -2, 0.5, NaN, Infinity, -Infinity, 255, 256, 1000, 65535, 2 ** 31 - 1, 2 ** 31, 2 ** 32 - 1, 2 ** 32, 2 ** 53, 1e300, 5e-324];
  const strings = ["", "a", "ab", "length", "0", "1", "-1", "constructor", "next", "\u0100\ud800", "abcabcabc".repeat(9), "x".repeat(300), "$&$1$`", "(a)|b", "[", "2020-01-01T00:00:00Z", '{"a":[1,2,{"b":3}]}', "0x10", "1n", "utf-16",
    '["\u0100\\n\\u0101", -12.5e-3, 123456789012345678901, {"key\u0100": [1, 2.5, "' + "long text ".repeat(40) + '"]}]', "[" + '{"id":1,"name":"a\\"b","v":1.25},'.repeat(30) + "0]", "\u00df\u0130\ufb01\u03a3 ".repeat(20), "wide\u0100".repeat(3000), "narrow".repeat(9000), "12345678901234567890".repeat(60), "2020-02-30", "Tue, 1 Jan 2030 10:00 GMT+0100", "a,b,,c", "%F0%9F%98%80%zz"];
  const keys = [0, 1, 2, 5, "a", "b", "length", "constructor", "next", "done", "value", "then", "return", "lastIndex", "exec", "flags", "index", Symbol.iterator, Symbol.species, Symbol.toPrimitive, Symbol.isConcatSpreadable, Symbol.match, Symbol.replace, Symbol.split, Symbol.asyncIterator, Symbol.hasInstance, Symbol.unscopables, Symbol.toStringTag];
  const attempt = (f) => {
    try {
      return f();
    } catch (error) {
      return error;
    }
  };
  const disturb = () => {
    if (depth > 3 || budget-- < 0) return;
    depth++;
    for (let i = random(3); i >= 0; i--) attempt(pick(actions));
    depth--;
  };
  let current = [], focus = [];
  const target = () => (current.length && random(5) < 3 ? pick(current) : pick(pool));
  const wreck = () => {
    const o = target();
    const buffer = ArrayBuffer.isView(o) ? o.buffer : o;
    if (Array.isArray(o)) o.length = random(3);
    else if (o instanceof Map || o instanceof Set) o.clear();
    else if (buffer instanceof ArrayBuffer) random(3) && buffer.resizable ? buffer.resize(random(3) * 8) : buffer.transfer();
    else for (const k of own(o)) delete o[k];
    collect(true);
    const junk = [];
    for (let i = 0; i < 100; i++) junk.push([i, i, i, i], { i }, new Array(20).fill(0x41414141));
  };
  const actions = [
    () => collect(true), () => collect(false),
    () => { target().length = random(4); }, () => { target().length = random(3000); },
    () => { const a = target(); for (let i = random(200); i > 0; i--) a.push(i % 3 ? i : { i }); },
    () => target().splice(random(3), random(9)), () => target().shift(), () => target().reverse(), () => target().fill(value()),
    () => { target()[random(40)] = value(); }, () => { target()[pick(keys)] = value(); }, () => { target()[random(100000)] = 1.5; },
    () => { delete target()[pick(keys)]; }, () => { const o = target(); for (const k of own(o)) delete o[k]; },
    () => define(target(), pick(keys), { get() { disturb(); return value(); }, set() { disturb(); }, configurable: true, enumerable: true }),
    () => define(target(), pick(keys), { value: value(), writable: random(2) > 0, configurable: random(2) > 0 }),
    () => { Object.setPrototypeOf(target(), pick([null, target(), Array.prototype, Object.prototype])); },
    () => Object.freeze(target()), () => Object.preventExtensions(target()),
    () => target().transfer(), () => target().resize(random(70)), () => target().buffer.resize(random(70)), () => target().buffer.transfer(random(70)),
    () => target().clear(), () => target().delete(value()), () => target().set(value(), value()), () => target().add(value()),
    () => { for (let i = 0; i < 60; i++) target().set(i, {}); }, () => { for (let i = 0; i < 60; i++) target().add({}); },
    () => target().next(value()), () => target().return(value()), () => target().throw(value()),
    () => { target().lastIndex = value(); }, () => target().compile(pick(strings), pick(["g", "y", "u", "v", "i", ""])),
    () => { Array.prototype[random(6)] = value(); }, () => { delete Array.prototype[random(6)]; },
    () => { const junk = []; for (let i = 0; i < 400; i++) junk.push({ i }, [i], "s" + i, i + 0.5); return junk.length; },
    () => step(), () => step(),
    () => define(Error, "prepareStackTrace", { value(error, sites) { disturb(); return pick([sites, error, sites.map(String), value()]); }, writable: true, configurable: true }),
    () => { Error.stackTraceLimit = pick(numbers); }, () => Error.captureStackTrace(target()), () => keep(new Error("s")).stack,
  ];
  for (let i = 0; i < 20; i++) actions.push(wreck);
  const makers = [
    () => [], () => [1, 2, 3, 4, 5], () => [1.5, , 2.5, , 3], () => [{}, [], "a", 1n, null, undefined, Symbol()], () => new Array(random(60)), () => Array.from({ length: random(300) }, (_, i) => i ^ 5),
    () => ({ a: 1, b: { c: 2 } }), () => ({ length: random(20), 0: 1, 1: {}, 5: "x" }), () => ({ __proto__: null, a: [] }),
    () => new Map([[1, {}], ["a", []], [{}, 1]]), () => new Set([1, "b", {}, 2.5]), () => new WeakMap(), () => new WeakSet([{}]), () => new WeakRef({}),
    () => new (pick([Int8Array, Uint8ClampedArray, Uint16Array, Int32Array, Float16Array, Float32Array, Float64Array]))(random(40)), () => new (pick([BigInt64Array, BigUint64Array]))(random(20)),
    () => new ArrayBuffer(random(64)), () => new ArrayBuffer(random(32), { maxByteLength: 64 }), () => new Uint8Array(new ArrayBuffer(24, { maxByteLength: 64 })), () => new Float64Array(new ArrayBuffer(24, { maxByteLength: 64 }), 8), () => new DataView(new ArrayBuffer(24, { maxByteLength: 64 }), random(9)),
    () => new SharedArrayBuffer(8, { maxByteLength: 32 }), () => new Date(random(2 ** 31)), () => new Error("e", { cause: value() }),
    () => /a(b)?|(?<n>c)/g, () => /(?:)/y, () => /[^x]*?b/dgu, () => new RegExp(pick(strings), pick(["g", "", "y", "v"])),
    () => (function* () { try { for (let i = random(40); i > 0; i--) { disturb(); yield value(); } } finally { disturb(); } })(),
    () => (async function* () { yield value(); disturb(); yield value(); })(),
    () => new Promise((resolve, reject) => { disturb(); (random(3) ? resolve : reject)(value()); }),
    () => function (...rest) { disturb(); return random(2) ? value() : rest[0]; }, () => (a, b) => { disturb(); return random(3) ? (a > b) - (a < b) : value(); }, () => class { constructor() { disturb(); this.a = value(); } static get [Symbol.species]() { disturb(); return pick([this, Array, undefined, function () { return target(); }]); } },
    () => { const a = [1, 2, 3, 4]; a.constructor = { get [Symbol.species]() { disturb(); return function (n) { disturb(); return pick([target(), new Array(random(5))]); }; } }; return a; },
    () => { class A extends Array { get [random(4)]() { disturb(); return value(); } } return A.from([1, 2, 3, 4]); },
    () => new Proxy(target(), { __proto__: new Proxy({}, { get(_, trap) { return (...args) => { disturb(); return apply(reflect[trap].value, Reflect, args); }; } }) }),
    () => ({ [Symbol.iterator]() { let n = random(9); return { next() { disturb(); return { done: n-- <= 0, value: value() }; }, return() { disturb(); return {}; } }; } }),
    () => ({ then(resolve) { disturb(); resolve(value()); } }), () => Symbol("s"), () => "s".repeat(random(50)) + random(99), () => 2n ** BigInt(random(200)), () => Object(pick(["str", 1, true, 1n, Symbol()])),
    () => Array.from({ length: random(60) }, (_, i) => ({ id: i, name: "n" + (i * 7919 % 61), v: i / 4 })), () => Array.from({ length: random(200) }, (_, i) => (i * 7919 % 211) + (random(9) ? "" : "\u0100")), () => Array.from({ length: random(200) }, (_, i) => (i * 7919 % 211) / 2),
    () => 3n ** BigInt(random(12000)), () => -(7n ** BigInt(random(3000))) + 1n, () => pick(strings) + pick(strings) + random(1000), () => pick(strings).split(pick(["", "a", ",", " "])),
    () => { const o = {}; for (let i = random(90); i > 0; i--) o["k" + i] = i; return o; }, () => { const a = []; a[random(5000)] = 1; a[3] = {}; return a; },
    () => import(pick(["./plain", "./async", "./async2", "./throw", "./throw2", "./data.json", "missing"]) + random(6), random(2) ? undefined : { with: { type: pick(["json", "text", evil()]) } }),
    () => new DisposableStack(), () => new FinalizationRegistry(() => disturb()), () => Object.create(target()), () => (function () { return arguments; })(value(), value(), value()),
  ];
  const evil = () => {
    const kind = random(4);
    if (kind === 0) return { valueOf() { disturb(); return pick(numbers); } };
    if (kind === 1) return { toString() { disturb(); return pick(strings); }, valueOf: undefined };
    if (kind === 2) return { [Symbol.toPrimitive]() { disturb(); return pick([pick(numbers), pick(strings), 1n, pick(keys)]); } };
    return { get a() { disturb(); return value(); }, get length() { disturb(); return random(30); }, get 0() { disturb(); return value(); }, get done() { disturb(); return random(4) === 0; }, get value() { disturb(); return value(); } };
  };
  function value() {
    const kind = random(14);
    if (kind > 11) return evil();
    if (kind < 2) return pick(numbers);
    if (kind < 3) return pick(strings);
    if (kind < 5) return evil();
    if (kind < 6) return pick([undefined, null, true, false, 0n, -5n, ...keys]);
    if (kind < 7 && budget > 0) return keep(attempt(pick(makers)));
    return target();
  }
  function keep(v) {
    if (pool.length < 40) pool.push(v);
    else pool[random(40)] = v;
    return v;
  }
  const inherits = (o, holder) => {
    for (let i = 0; i < 8 && ((typeof o === "object" && o !== null) || typeof o === "function"); i++) {
      if (o === holder) return true;
      o = protoOf(o);
    }
    return false;
  };
  const sources = new Map();
  const receiver = (holder) => {
    if (typeof holder === "function" || !sources.has(holder)) return holder;
    for (let i = 0; i < 6; i++) {
      const candidate = target();
      if (attempt(() => inherits(candidate, holder)) === true) return candidate;
    }
    return keep(pick(sources.get(holder))());
  };
  function step() {
    const [f, holder] = random(4) ? pick(focus) : pick(functions), args = [];
    for (let i = random(5); i > 0; i--) args.push(random(4) ? value() : pick(callables)());
    const self = random(5) ? receiver(holder) : value();
    const outer = current;
    current = [self, self, ...args];
    const result = attempt(() => (random(6) ? apply(f, self, args) : construct(f, args)));
    current = outer;
    return keep(result);
  }
  const callables = makers.filter((make) => typeof attempt(make) === "function");
  callables.push(() => [value(), value(), value()], () => target());
  makers.push(() => Object(pick(["str", "\u0100", 1.5, true, 7n, Symbol("w")])), () => new Map([[1, 2]]).entries(), () => new Set([1, {}]).values(), () => [1, 2, 3].values(), () => "abc"[Symbol.iterator](), () => "aXbX".matchAll(/x/gi),
    () => [1, 2, 3, 4].values().map((x) => { disturb(); return x; }), () => Iterator.from({ next() { disturb(); return { done: random(5) === 0, value: value() }; } }), () => new AsyncDisposableStack(), () => new AggregateError([1]), () => (async () => { await 0; disturb(); })());
  pool.push({}, [1]);
  focus = functions;
  for (let round = 0; round < 4; round++) for (const make of makers) {
    budget = 0;
    for (let o = attempt(() => Object(make())), i = 0; typeof o === "object" && o !== null && i < 6; o = protoOf(o), i++) {
      if (!sources.has(o)) sources.set(o, []);
      if (!sources.get(o).includes(make)) sources.get(o).push(make);
    }
  }
  sources.delete(Object.prototype);
  pool.length = 0;
  globalThis.reenter = (start, steps = 60) => {
    seed = start;
    budget = 400;
    current = [];
    focus = [pick(functions), pick(functions), pick(functions)];
    for (let i = 0; i < 12; i++) keep(pick(makers.slice(0, 27))());
    for (let i = 0; i < steps; i++) attempt(() => {
      const r = step();
      if (random(4) === 0) disturb();
      if (random(5) === 0) for (const x of r) if (random(6) === 0) break;
    });
    Promise.resolve().then(() => { budget = 50; for (let i = 0; i < 5; i++) attempt(step); });
  };
}();
