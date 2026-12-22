function show(label, f) {
  let r;
  try { r = f(); } catch (e) { r = e.constructor.name; }
  console.log(label, typeof r === "string" ? r : JSON.stringify(r));
}
const sizes = [3, 40, 300, 700, 3000, 5000, 40000];
for (const n of sizes) {
  show("create " + n, () => { const a = new Array(n); return [a.length, 0 in a, a[0] === undefined, a[n - 1] === undefined, a[n] === undefined, a[-1] === undefined, Object.keys(a).length]; });
  show("fill up " + n, () => { const a = new Array(n); for (let i = 0; i < n; i++) a[i] = i; return [a.length, a[0], a[n - 1], a.reduce((x, y) => x + y, 0)]; });
  show("fill down " + n, () => { const a = new Array(n); for (let i = n - 1; i >= 0; i--) a[i] = i; return [a.length, a[0], a[n - 1], a.indexOf(1)]; });
  show("some " + n, () => { const a = new Array(n); a[2] = "x"; a[n >> 1] = {}; return [a.length, Object.keys(a), a.findIndex((x) => x !== undefined), a.lastIndexOf(undefined)]; });
  show("append " + n, () => { const a = new Array(n); a.push(1, 2); a[n + 2] = 3; return [a.length, Object.keys(a), a[n], a.pop(), a.length]; });
  show("beyond " + n, () => { const a = new Array(n); a[n * 3] = 1; return [a.length, Object.keys(a)]; });
  show("fill method " + n, () => { const a = new Array(n).fill(7); return [a.length, a[0], a[n - 1], a.every((x) => x === 7)]; });
  show("fill part " + n, () => { const a = new Array(n).fill("s", 1, 3); return [a.length, Object.keys(a), a[1], a[2]]; });
  show("fill object " + n, () => { const o = {}; const a = new Array(n).fill(o); return [a.length, a[0] === o, a[n - 1] === o]; });
  show("length " + n, () => { const a = new Array(n); a.length = 2; a.length = n + 1; a[1] = 5; return [a.length, Object.keys(a)]; });
  show("spread " + n, () => { const a = [...new Array(n)]; return [a.length, 0 in a, n - 1 in a, a[0] === undefined]; });
  show("keys " + n, () => { const a = [...Array(n).keys()]; return [a.length, a[n - 1]]; });
  show("entries " + n, () => { let c = 0; for (const [i, v] of new Array(n).entries()) if (v === undefined) c += i; return c; });
  show("of " + n, () => { let c = 0; for (const v of new Array(n)) c += v === undefined; return c; });
  show("from " + n, () => { const a = Array.from(Array(n), (_, i) => i); return [a.length, a[n - 1]]; });
  show("apply " + n, () => Math.max.apply(null, new Array(Math.min(n, 5000)).fill(3)));
  show("map " + n, () => { let c = 0; const a = new Array(n).map(() => c++); return [a.length, c, 0 in a]; });
  show("join " + n, () => new Array(n).join("ab").length);
  show("reverse sort " + n, () => { const a = new Array(n); a[1] = 2; a[2] = 1; a.sort(); const k = Object.keys(a); a.reverse(); return [k, Object.keys(a), a.length]; });
  show("concat slice " + n, () => { const a = [1].concat(new Array(n), 2); return [a.length, Object.keys(a), a.slice(1, 3).length, a.splice(1, n).length, a]; });
  show("json " + n, () => JSON.stringify(new Array(n)).length);
  show("includes " + n, () => { const a = new Array(n); return [a.includes(undefined), a.indexOf(undefined), a.at(-1) === undefined]; });
  show("shift " + n, () => { const a = new Array(n); a.unshift(1); a.shift(); a.shift(); return [a.length, Object.keys(a)]; });
  show("define " + n, () => { const a = new Array(n); Object.defineProperty(a, 1, { value: 1 }); a[1] = 2; a[0] = 3; return [a.length, Object.keys(a), a[1], a[0]]; });
  show("delete " + n, () => { const a = new Array(n); a[0] = 1; delete a[0]; const x = a[0]; a[0] = 2; return [x === undefined, a[0], a.length]; });
  show("named " + n, () => { const a = new Array(n); a.name = "n"; a.other = 1; a[1] = 1; a.third = 2; return [a.name, a.other, a.third, a.length, Object.keys(a)]; });
}
for (const n of [5, 5000]) {
  "use strict";
  const strict = new Function("a", "i", "v", "'use strict'; a[i] = v; return a[i];");
  show("frozen " + n, () => { const a = Object.freeze(new Array(n)); a[0] = 1; return [0 in a, a.length, Object.isFrozen(a)]; });
  show("frozen strict " + n, () => strict(Object.freeze(new Array(n)), 0, 1));
  show("sealed " + n, () => { const a = Object.seal(new Array(n)); a[0] = 1; return [0 in a, a.length]; });
  show("sealed strict " + n, () => strict(Object.seal(new Array(n)), 0, 1));
  show("not extensible " + n, () => { const a = Object.preventExtensions(new Array(n)); a[0] = 1; return [0 in a, a.length]; });
  show("fixed length " + n, () => { const a = new Array(n); Object.defineProperty(a, "length", { writable: false }); a[0] = 1; a[n] = 2; return [a[0], n in a, a.length]; });
  show("fixed strict " + n, () => { const a = new Array(n); Object.defineProperty(a, "length", { writable: false }); return strict(a, n, 2); });
  show("own proto " + n, () => { const p = []; const a = new Array(n); Object.setPrototypeOf(a, p); a[1] = 4; return [a[1], a[0] === undefined, a.length]; });
  show("subclass " + n, () => { class A extends Array {} const a = new A(n); a[0] = 1; const b = a.map((x) => x); return [a.length, a[0], b instanceof A, b.length]; });
}
let log = [];
const proxied = new Array(700);
Object.setPrototypeOf(proxied, new Proxy([], { get(t, k, r) { log.push(String(k)); return 9; }, set(t, k, v, r) { log.push("set " + String(k)); return true; }, has(t, k) { return false; } }));
show("proxy", () => { const x = proxied[3]; proxied[4] = 1; return [x, 4 in proxied, log]; });
const early = new Array(700), later = [, 1];
Object.defineProperty(Array.prototype, 5, { configurable: true, get() { return "got"; }, set(v) { log.push("setter " + v); } });
log = [];
show("setter", () => { early[5] = 1; later[5] = 2; const f = new Array(6); f[5] = 3; return [early[5], later[5], later.length, f[5], [...new Array(6)], log]; });
delete Array.prototype[5];
show("after", () => { early[5] = 1; const f = new Array(6); f[5] = 3; return [early[5], f, f[4] === undefined]; });
