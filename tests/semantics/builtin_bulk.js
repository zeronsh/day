const show = (...a) => console.log(a.map((x) => typeof x === "string" ? x : JSON.stringify(x)).join(" "));
const holes = [1, , 3, "x", 2.5];
show(Object.keys(holes), Object.values(holes), Object.entries(holes));
show(Object.keys([7, 8]), Object.values([7, undefined, 8]).length, Object.entries(["a"]));
const extra = [1, 2];
extra.k = 3;
show(Object.keys(extra), Object.values(extra), Object.entries(extra));
const frozen = Object.freeze([4, 5]);
show(Object.keys(frozen), Object.values(frozen));
const copy = Object.values(frozen);
copy.push(6);
show(copy);

show(new Array(5).join("-"), new Array(1).join("-") === "", new Array(3).join("ab"), new Array(4000).join("xy").length);
show([, , 1].join("-"), [, ,].join(), [null, undefined, , 0].join("+"));
Array.prototype[1] = "p";
show([, , ,].join("-"), Object.values([, , 1]), [[, 1], [, , 2]].flat(), Array.from([, ,]), [...[, ,]]);
delete Array.prototype[1];

show([[1, 2], [3, , 4], [], 5, [[6]], "s", [undefined]].flat());
show([[1, [2, [3, [4]]]]].flat(Infinity), [[1, [2, [3]]]].flat(0), [[1, [2, [3]]]].flat(2));
const many = [];
for (let i = 0; i < 300; i++) many.push([i, i + 0.5]);
show(many.flat().length, many.flat()[599], many.flat().reduce((a, b) => a + b, 0));

show([1, 2, 3].includes("3"), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, "yes", 1.5].includes("yes"), [1, 2, 3, 4, 5, 6, 7, 8, 9, "y", 10].indexOf("y"));
for (let n = 0; n < 40; n++) {
  const a = Array.from({ length: 40 }, (_, i) => i === n ? "key" : i % 3 ? i : i % 2 ? null : 0.5);
  if (a.indexOf("key") !== n || !a.includes("key") || a.includes("other")) show("wrong", n);
}

const map = new Map([["a", 1], ["b", 2], ["c", 3]]);
map.delete("b");
const it = map.entries();
it.next();
show([...map], [...it], Array.from(map.entries()), [...new Set([1, 2]).entries()]);
const seen = [...map];
seen[0][1] = 9;
show(map.get("a"));

show([..."añb"], [..."дом😀x"], Array.from("\ud83d\ud83d\ude00z").length, [..."дд"][0] === "д");
const own = String.prototype[Symbol.iterator];
String.prototype[Symbol.iterator] = function* () { yield "own"; };
show([..."abc"], Array.from("abc"));
String.prototype[Symbol.iterator] = own;
const step = Object.getPrototypeOf(""[Symbol.iterator]());
const next = step.next;
let calls = 0;
step.next = function () { calls++; return next.call(this); };
show([..."abc"], Array.from("дe"), calls);
step.next = next;
show([..."abc"], Array.from("дe"), calls);

const big = {};
for (let i = 0; i < 500; i++) big["k" + i] = i;
const clone = { ...big };
clone.k3 = "new";
clone.more = 1;
delete clone.k7;
show(big.k3, big.k7, "more" in big, Object.keys(clone).length, Object.keys(big).length, clone.k499);
const assigned = Object.assign({}, big);
assigned.k0 = "z";
delete big.k1;
show(big.k0, assigned.k1, Object.keys(assigned).length, Object.keys({ ...big }).length, { ...big }.k499, Object.assign({}, big).k499);
const locked = Object.freeze({ ...big });
show(Object.isFrozen(locked), Object.isFrozen(big), Object.isFrozen({ ...locked }), Object.isFrozen(Object.assign({}, locked)), Object.isExtensible(Object.assign({}, locked)));
show(Object.getOwnPropertyDescriptor(Object.assign({}, Object.freeze({ a: 1 })), "a"));
show(Object.getOwnPropertyDescriptor(Object.assign({}, Object.preventExtensions({ a: 1 })), "a"), Object.isExtensible(Object.assign({}, Object.preventExtensions({ a: 1 }))));
const dunder = Object.assign({}, JSON.parse('{"__proto__": {"x": 1}, "y": 2}'));
show(Object.keys(dunder), dunder.x, Object.getPrototypeOf(dunder) === Object.prototype);
const log = [];
Object.defineProperty(Object.prototype, "trap", { set(v) { log.push(v); }, configurable: true });
show(Object.keys(Object.assign({}, { trap: 1, other: 2 })), log);
delete Object.prototype.trap;
show(Object.keys(Object.assign({}, { trap: 1, other: 2 })), log);
class Point { constructor() { this.x = 1; this.y = 2; this.z = 3; this.w = 4; this.v = 5; } }
const plain = Object.assign({}, new Point());
show(plain, Object.getPrototypeOf(plain) === Object.prototype, plain instanceof Point);
const into = {};
Object.assign(into, { a: 1, b: 2 }, { b: 3, c: 4 });
into.d = 5;
show(into);

const names = ["union", "intersection", "difference", "symmetricDifference", "isSubsetOf", "isSupersetOf", "isDisjointFrom"];
const sets = [new Set(), new Set([1]), new Set([1, 2, 3]), new Set([3, 4]), new Set([5, 6, 7, 8])];
const all = () => sets.map((a) => sets.map((b) => names.map((n) => { const r = a[n](b); return r instanceof Set ? [...r].join("") : Number(r); }).join("/")).join(" ")).join("\n");
const before = all();
show(before);
const trace = [];
class Loud extends Set {
  get size() { trace.push("size"); return super.size; }
  has(v) { trace.push("has"); return super.has(v); }
  keys() { trace.push("keys"); return super.keys(); }
}
for (const n of names) new Set([1, 2, 3])[n](new Loud([2, 9]));
show(trace.join());
const has = Set.prototype.has;
Set.prototype.has = function (v) { trace.push("patched"); return has.call(this, v); };
trace.length = 0;
new Set([1]).isSubsetOf(new Set([1, 2]));
Set.prototype.has = has;
const setStep = Object.getPrototypeOf(new Set().values());
setStep.return = function () { trace.push("return"); return {}; };
new Set([1, 2]).isSupersetOf(new Set([5, 1]));
delete setStep.return;
new Set([1, 2]).isSupersetOf(new Set([5, 1]));
const size = Object.getOwnPropertyDescriptor(Set.prototype, "size");
Object.defineProperty(Set.prototype, "size", { get() { trace.push("measured"); return size.get.call(this); }, configurable: true });
new Set([1]).isSubsetOf(new Set([1, 2]));
Object.defineProperty(Set.prototype, "size", size);
show(trace.join(), all() === before);
