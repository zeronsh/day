const log = (...a) => console.log(...a.map(String));
const shapes = [];
for (let i = 0; i < 12; i++) { const o = {}; for (let j = 0; j <= i; j++) o["k" + j] = j; o.tag = "t" + i; shapes.push(o); }
class Base { constructor(v) { this.v = v; } get tag() { return "getter " + this.v; } get length() { return this.v * 2; } }
class Left extends Base { constructor(v) { super(v); this.left = 1; } }
class Right extends Base { constructor(v) { super(v); this.right = 1; this.more = 2; } get tag() { return "right " + super.tag; } }
Number.prototype.tag = "number"; Boolean.prototype.tag = "boolean"; String.prototype.tag = "string";
const mixed = [...shapes, new Base(1), new Left(2), new Right(3), 5, 1.5, -0, true, false, "abc", Symbol("s"), 7n, [1, 2], () => 1];
const tagOf = (x) => x.tag, lengthOf = (x) => x.length;
for (let round = 0; round < 3; round++) log(mixed.map(tagOf).join());
for (let round = 0; round < 3; round++) log([..."ab", "", [1, 2, 3], new Left(4), { length: "own" }, function (a, b) {}, new Uint8Array(6), new String("four"), 12, true, [], "x".repeat(70), new Right(5), new Array(4294967295)].map(lengthOf).join());
Object.defineProperty(Base.prototype, "tag", { get() { return "changed " + this.v; } });
log([new Base(1), new Left(2), new Right(3)].map(tagOf).join());
delete Number.prototype.tag;
Boolean.prototype.tag = "again";
log([1, 2.5, true, "s"].map(tagOf).join());
for (const bad of [null, undefined]) try { tagOf(bad); } catch (e) { log(e.name, e.message); }

const failing = { get tag() { throw new RangeError("from getter"); } };
for (let i = 0; i < 3; i++) try { tagOf(failing); } catch (e) { log(e.message); }
const deep = { get tag() { return this.n-- > 0 ? tagOf(this) + 1 : 0; }, n: 200 };
log(tagOf(deep), deep.n);
const bySymbol = Symbol("k"), keyed = [{ get [bySymbol]() { return this.a; }, a: 1 }, { get [bySymbol]() { return this.b; }, b: 2, c: 3 }, { [bySymbol]: 9 }, [], "str", 4];
for (let i = 0; i < 3; i++) log(keyed.map((o) => o[bySymbol]).join());

const copy = (from) => { const to = {}; for (const k in from) to[k] = from[k]; return to; };
for (let i = 0; i < 4; i++) log(JSON.stringify(copy(shapes[6])));
const frozenParent = Object.freeze({ k1: "frozen" }), child = Object.create(frozenParent);
child["k" + 0] = 1; child["k" + 1] = 2;
log(JSON.stringify(child), child.k1);
const seen = [], withSetter = Object.create({ set k2(v) { seen.push(v); } });
for (const k of ["k0", "k1", "k2"]) withSetter[k] = k;
log(JSON.stringify(withSetter), seen);
const fill = (o, keys) => { for (const k of keys) o[k] = k; return o; };
for (let i = 0; i < 3; i++) fill({}, ["p", "q", "r"]);
log(JSON.stringify(fill(Object.preventExtensions({ p: 0 }), ["p", "q", "r"])));
log(JSON.stringify(fill(Object.freeze({ p: 0 }), ["p", "q"])));
Object.defineProperty(Object.prototype, "q", { set(v) { seen.push("proto " + v); }, configurable: true });
log(JSON.stringify(fill({}, ["p", "q", "r"])), seen);
delete Object.prototype.q;
log(JSON.stringify(fill({}, ["p", "q", "r"])));
(function () { "use strict"; try { fill(Object.freeze({}), ["p"]); log("no error"); } catch (e) { log(e.name); } })();

const slice = "-- some longer text é --".slice(3, 20), wide = "日本語 text", rope = ["left", "right"].reduce((a, b) => a + b.repeat(30), "");
for (const s of ["abc", slice, wide, rope, ""]) log([0, 1, 5, 16, 40, 400, -1].map((i) => s[i]).join("|"));
log(Object("boxed")[1], Object("boxed")[9]);
const list = [];
for (let i = 0; i < 50; i++) { list[i] = i; if (list[i + 1] !== undefined) log("unexpected"); }
log(list.length);
const args = function () { return [arguments[0], arguments[1], arguments[5], arguments.length]; };
log(args(1), args(), args(1, 2, 3, 4, 5, 6));
String.prototype[7] = "seven";
log("abc"[7], "abcdefghi"[7], "abc"[8]);
delete String.prototype[7];
Object.prototype[3] = "three";
log("abc"[3], [1][3], ({})[3], args()[3], (function () { return arguments[3]; })());
delete Object.prototype[3];
log("abc"[3], [1][3], ({})[3]);

function target(a, b, ...rest) { return [this === undefined ? "none" : typeof this, a, b, rest.join("+"), arguments.length].join(); }
const strictTarget = function (a, b) { "use strict"; return [this, a, b, arguments.length, new.target].join(); };
const bound = target.bind(null, 1), full = target.bind("s", 1, 2, 3, 4), twice = bound.bind(9, 8), strict = strictTarget.bind(7, "x");
for (let i = 0; i < 3; i++) log(bound(), bound(2, 3, 4), full(5), twice(7), strict("y", "z"), strict());
log(bound.name, bound.length, twice.name, full.length, (() => {}).bind().name, Math.max.bind(null, 1).name, class Q {}.bind().name);
const named = function () {}; Object.defineProperty(named, "name", { value: "renamed" }); Object.defineProperty(named, "length", { value: 5 });
log(named.bind(null, 1).name, named.bind(null, 1).length);
const uncurried = Function.prototype.call.bind(Object.prototype.hasOwnProperty), slices = Function.prototype.call.bind(Array.prototype.slice), join = Function.prototype.apply.bind(Array.prototype.join);
for (let i = 0; i < 3; i++) log(uncurried({ a: 1 }, "a"), uncurried([], "a"), slices([1, 2, 3], 1), join([1, 2], ["-"]), Math.max.bind(null)(3, 4), [1, 2].push.bind([5])(6, 7));
for (const f of [class K {}.bind(), Function.prototype.call.bind(1)]) try { f(); } catch (e) { log(e.name); }
const boundGenerator = function* (a, b) { yield a; yield b; yield this.x; }.bind({ x: 3 }, 1);
log([...boundGenerator(2)]);
const thrower = function (m) { throw new Error(m); }.bind(null, "bound error");
for (let i = 0; i < 2; i++) try { thrower(); } catch (e) { log(e.message, /bound error/.test(e.message)); }
const recursive = function (n) { return n ? recursiveBound(n - 1) + 1 : 0; }, recursiveBound = recursive.bind(null);
log(recursiveBound(5000));
const endless = function () { return endlessBound(); }, endlessBound = endless.bind(null);
try { endless(); } catch (e) { log(e.name); }
