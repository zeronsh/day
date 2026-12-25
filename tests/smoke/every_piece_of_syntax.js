#!/usr/bin/env day
const text = `var \u03c0 = 3.14_15, \\u{61}b = 0xFFn, s = 'a\\u{1F600}\\x41\\
b', re = /[/\\]]+(?<n>a|b)\\k<n>/giu, t = \`x\${\`y\${1}\`}z\`;
async function* gen({a = 1, b: [c, , ...d], ...rest}, ...more) {
  for await (const x of more) { yield* x; await x ?? (yield) }
  label: for (let i = 0, n = 10; i < n; i++) { if (i % 2) continue label; else break label }
  return async (p, {q} = {}, [r = 2] = []) => { await p; ({q, r: r} = p) };
}
class A extends (class {}) {
  static #count = 0; #x = 1; ['computed' + 1] = 2; static { this.#count++; var z }
  constructor(a, b) { super(a); this.#x = b; new.target }
  get x() { return this.#x } set x(v) { this.#x = v } static async *m() {} 'str'() {} 42() {}
  static has(o) { return #x in o && super.toString?.()?.[0]?.y }
}
switch (s) { case 1: let y; break; default: { function hoisted() {} } }
try { throw new Error } catch ({message}) { debugger } finally { delete s.x }
do { with ({}) void 0 } while (typeof s !== 'string' ? 1 : 0)
var o = { __proto__: null, get a() { return 1 }, set a(v) {}, async b() {}, *c() {}, async *d() {}, [s]: 1, \u03c0, 'q': 2, 1.5: 3, ...s };
for (var k in o) if (k) s ||= k; else s **= 2 >>> 1
x = a => ({}), y = async z => z, w = (a, b) => a + b
<!-- html comment
;[a, b.c, [d] = [], ...e] = [1, , 2]; import('x', {with: {}}).then(async () => {})`;
const parsed = (part) => { try { Function(part); return "ok" } catch (e) { return e.name } };
console.log(parsed(text), text.length);
let accepted = [], cut = [];
for (let i = 0; i < text.length; i++) {
  const kind = parsed(text.slice(0, i));
  if (kind === "ok") accepted.push(i); else if (kind !== "SyntaxError") console.log(i, kind);
  if (parsed(text.slice(0, i) + text.slice(i + 1)) === "ok") cut.push(i);
}
console.log(accepted.join(" "));
console.log(cut.join(" "));
