const HEAD = `let left = 0;
const big = (n, f) => { const s = new Set; for (let i = 0; i < n; i++) s.add(f(i)); return s; };
const without = (s, n) => { let i = 0; for (const x of s) if (i++ % n) s.delete(x); return s; };
const like = (size, keys, act, wrong) => ({ size, has(x) { act(x); return typeof x === "number" ? x % 2 === 0 : wrong === 1 ? "yes" : 0; }, keys() { let i = 0; if (wrong === 2) return 5; return { next() { act(i); return wrong === 3 && i > 2 ? 7 : { done: i >= keys.length, value: keys[i++] }; }, return() { P("closed"); if (wrong === 4) throw new SyntaxError; return {}; } }; } });
const V = (r) => r instanceof Set ? [r.size, ...[...r].slice(0, 9), "..", ...[...r].slice(-6)] : r;`;

const KEYS = ["1", "2", "3", "4", "-0", "0", "NaN", "1.5", "2 ** 40", "'a'", "'ab' + 1", "'\\u0436b'", "'x'.repeat(30)", "1n", "2n ** 70n", "-5n", "null", "undefined", "true", "P", "S", "Symbol.iterator", "'2'"];
const FILL = ["i", "i * 2", "i % 3 ? i : 'k' + i", "i % 5 ? i * 2 : BigInt(i) << 66n", "'k' + i", "i / 2", "-i"];
const OPS = ["union", "intersection", "difference", "symmetricDifference", "isSubsetOf", "isSupersetOf", "isDisjointFrom"];

function set(r) {
  const small = () => `new Set([${r.list(r.int(7), () => r.pick(KEYS)).join(", ")}])`, large = () => `big(${r.pick([9, 33, 100, 400])}, (i) => ${r.pick(FILL)})`;
  return r.weighted([[4, small], [3, large], [1.5, () => `without(${large()}, ${r.range(2, 9)})`], [0.3, () => `new (class extends Set { has() { return true; } })([1, 2])`]])();
}

function act(r) {
  const one = () => r.pick(["s.delete(x)", "s.delete(x + 1)", "s.size < 60 && s.add(x + 20)", "s.clear()", "s.add('new')", "s = new Set", "Set.prototype.has.x = 1", "[...s].length", "s.forEach((y) => s.delete(y))"]);
  return r.chance(0.3) ? "() => {}" : `(x) => { if (left-- > 0${r.chance(0.5) ? ` && x === ${r.int(5)}` : ""}) { ${r.list(r.range(1, 2), one).join("; ")}; } }`;
}

function other(r) {
  return r.weighted([[5, () => set(r)], [4, () => `like(${r.pick(["0", "1", "3", "100", "'4'", "NaN", "-1", "Infinity", "{ valueOf() { s.clear(); return 2; } }"])}, [${r.list(r.int(9), () => r.pick(KEYS)).join(", ")}], ${act(r)}, ${r.weighted([[6, 0], [1, 1], [0.5, 2], [0.5, 3], [0.5, 4]])})`], [1, () => `new Map([[1, 2], ['a', 3], [${r.pick(KEYS)}, 4]])`], [0.3, () => r.pick(["[1, 2]", "{}", "5", "new WeakSet", "s"])]])();
}

function patched(r, text) {
  const what = r.pick(["has", "keys", "next", ...(text.includes("Superset") ? [] : ["return"])]), at = what === "next" || what === "return" ? "Object.getPrototypeOf(new Set().values())" : "Set.prototype";
  const old = what === "return" ? "undefined" : `${at}.${what}`;
  return `{ const at = ${at}, old = ${old}; let n = 0; at.${what} = function (...a) { n++; return old ? old.apply(this, a) : {}; }; let r; try { r = ${text}; } finally { ${what === "return" ? "delete at.return" : `Object.defineProperty(at, "${what}", { value: old, enumerable: false })`}; } return [V(r), n]; }`;
}

export function sets(r) {
  const out = [HEAD];
  for (let i = 0; i < 30; i++) {
    const op = r.pick(OPS), text = `s.${op}(${other(r)})`;
    out.push(`{ left = 90; let s = ${set(r)}; P(${i}, "${op}", T(() => ${r.chance(0.12) ? patched(r, text) : `V(${text})`}), V(s)); }`);
    if (r.chance(0.3)) out.push(`{ left = 90; const s = ${set(r)}, out = []; let n = 0; T(() => s.forEach((x) => { out.push(x); if (n++ < ${r.pick([5, 80])}) (${act(r).replaceAll("s = new Set", "s.clear()")})(x); })); P(${i}, out.length, out.slice(0, 20), V(s)); }`);
  }
  return out.join("\n");
}
