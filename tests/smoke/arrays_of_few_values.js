const make = [
  () => { const a = [1, 2]; a[2000] = 3; return a; },
  () => { const a = []; a[2000] = 7; a[3] = 2; return a; },
  () => { const a = [1, 2]; a[2000] = 3; delete a[2000]; return a; },
  () => { const a = []; a.length = 2000; return a; },
  () => { const a = [1, 2, 3]; a.length = 9000; return a; },
  () => { const a = [1.5, 2]; a[2000] = 3; a.length = 5; return a; },
  () => { class L extends Array {} const a = new L(); a[2200] = 9; a[0] = 4; return a; },
  () => { const a = [5, 6]; a[3500] = 3; Object.freeze(a); return a; },
  () => { const a = [[1], [2]]; a[1700] = [3, 4]; return a; },
];
const say = (v) => {
  if (v && typeof v === "object" && typeof v.length === "number") { let s = v.length + ":"; let n = 0; for (let i = 0; i < v.length; i++) if (v[i] !== undefined && v[i] === v[i] && v[i] !== 0) { if (n++ < 6) s += i + "=" + String(v[i]).slice(0, 20) + ";"; } return s + n; }
  if (v && typeof v === "object" && v.size !== undefined) return "size " + v.size;
  return typeof v === "string" ? v.length + v.slice(0, 20) : String(v);
};
const T = [Int8Array, Uint8Array, Uint8ClampedArray, Int16Array, Uint16Array, Int32Array, Uint32Array, Float16Array, Float32Array, Float64Array, BigInt64Array];
const ways = {
  apply: (a) => (function () { return arguments; }).apply(null, a), applyrest: (a) => ((...r) => r).apply(null, a), max: (a) => Math.max.apply(null, a), chars: (a) => String.fromCharCode.apply(null, a),
  call: (a) => ((...r) => r)(...a), two: (a) => ((x, y, ...r) => [x, y, r.length])(...a), construct: (a) => Reflect.construct(function () { this.a = arguments; }, a).a, news: (a) => new (class { constructor(...r) { this.r = r; } })(...a).r,
  arr: (a) => new Array(...a), arrof: (a) => Array.of(...a), reflect: (a) => Reflect.apply((...r) => r, null, a), spread: (a) => [...a], twice: (a) => [0, ...a, ...a], from: (a) => Array.from(a), fromf: (a) => Array.from(a, (x) => x),
  set: (a) => new Set(a), set2: (a) => new Set(a.slice(0, 3).concat(a)), map: (a) => new Map(a.map((x, i) => [i, x]).filter(() => true)), obj: (a) => Object.keys(Object.assign([], a)), vals: (a) => Object.values(a), ents: (a) => Object.entries(a),
  concat: (a) => [9].concat(a, [8]), concat2: (a) => a.concat(a), flat: (a) => a.flat(), flat2: (a) => [a, [a]].flat(2), flatmap: (a) => a.flatMap((x) => [x, x]), flatmap2: (a) => [1, 2].flatMap(() => a),
  slice: (a) => a.slice(1), slice2: (a) => a.slice(0, 20), sorted: (a) => a.toSorted(), sortedf: (a) => a.toSorted((x, y) => x - y), reversed: (a) => a.toReversed(), spliced: (a) => a.toSpliced(1, 2, 7), withs: (a) => a.with(1, 4),
  sort: (a) => a.sort(), sortf: (a) => a.sort((x, y) => y - x), reverse: (a) => a.reverse(), splice: (a) => a.splice(1, 3, 1, 2, 3, 4, 5), splicea: (a) => (a.splice(2, 0, 5, 5), a), unshift: (a) => (a.unshift(1, 2), a), unshift2: (a) => (a.unshift(...a), a), shift: (a) => (a.shift(), a), pop: (a) => (a.pop(), a),
  push: (a) => (a.push(...a), a), fill: (a) => a.fill(3, 1, 9), copy: (a) => a.copyWithin(2, 0, 9), join: (a) => a.join(), json: (a) => JSON.stringify(a), str: (a) => String(a), incl: (a) => a.includes(undefined), index: (a) => a.indexOf(3), last: (a) => a.lastIndexOf(2), find: (a) => a.findLastIndex((x) => x === undefined),
  reduce: (a) => a.reduce((x, y) => x + y, 0), filter: (a) => a.filter((x) => x), mapd: (a) => a.map((x) => x), iter: (a) => a.values().map((x) => x).toArray(), itertake: (a) => a.values().take(30).toArray(), keys: (a) => [...a.keys()], entries: (a) => [...a.entries()].length, destr: (a) => { const [x, y, ...r] = a; return [x, y, r.length, ...r]; }, forof: (a) => { let n = 0; for (const x of a) n += x === undefined ? 1 : 10; return n; },
  zip: (a) => Iterator.concat ? [...Iterator.concat(a, a)] : [...a, ...a], group: (a) => Object.keys(Object.groupBy(a, (x) => typeof x)), mgroup: (a) => Map.groupBy(a, (x) => typeof x), raw: (a) => String.raw({ raw: a }, 1, 2), fromEntries: (a) => Object.keys(Object.fromEntries(a.map((x, i) => [i, x]).filter((x) => x))), ofsub: (a) => (class extends Array {}).from(a), bind: (a) => ((...r) => r).bind(null, ...a)(), sumf: (a) => Math.hypot(...a), blob: (a) => new Array(2000).concat(a),
  lens: (a) => (a.length = 3, a), cat3: (a) => Array.prototype.concat.apply([], a), args: (a) => (function () { return [...arguments]; }).apply(null, a), arglike: (a) => (function () { return Array.from(arguments); }).apply(null, a),
};
for (const K of T) {
  const w = (x) => K === BigInt64Array ? x.map((v) => BigInt(v | 0)) : x;
  ways["new" + K.name] = (a) => new K(w(a)); ways["from" + K.name] = (a) => K.from(w(a)); ways["fromf" + K.name] = (a) => K.from(w(a), (x) => x); ways["of" + K.name] = (a) => K.of(...w(a)); ways["set" + K.name] = (a) => { const t = new K(9010); t.set(w(a), 3); return t; }; ways["obj" + K.name] = (a) => new K({ length: a.length, 0: w(a)[0] ?? w([1])[0] });
}
for (const [name, f] of Object.entries(ways)) make.forEach((m, i) => { let r; try { r = say(f(m())); } catch (e) { r = e.name; } print(name, i, r); });
