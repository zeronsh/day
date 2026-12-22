const limited = typeof process === "undefined";
const grow = {
  objects() { let x = null; for (;;) x = { x }; },
  arrays() { const a = []; for (;;) a.push([1, 2, 3]); },
  pushes() { const a = []; for (;;) a.push(1); },
  names() { const o = {}; for (let i = 0;; i++) o["k" + i] = i; },
  map() { const m = new Map(); for (let i = 0;; i++) m.set(i, i); },
  buffers() { const a = []; for (;;) a.push(new ArrayBuffer(1 << 20)); },
  mapped() { Array.from({ length: 4e9 }, (_, i) => i); },
  spread() { return [...(function* () { for (;;) yield {}; })()]; },
  recursion() { (function f(...a) { f(...a, 1); })(); },
};
for (const name in grow) {
  let caught = !limited;
  if (limited) try { grow[name](); } catch (e) { caught = e instanceof RangeError; }
  console.log(name, caught);
}

const sparse = [];
sparse[4000000] = "far";
sparse.push("next");
const joined = [...sparse.slice(3999999), ...[7]];
console.log(sparse.length, sparse[4000001], joined.length, joined.join("|"));
let kept = 0;
for (let i = 0; i < 300; i++) kept += new ArrayBuffer(1 << 18).byteLength === 1 << 18;
console.log(kept);
