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

const held = [];
let thrown = 0;
try { while (limited || held.length < 9) held.push(new ArrayBuffer(1 << 20)); } catch (e) { thrown++; }
for (let round = 0; round < 60; round++) {
  try { for (let i = 0, s = 0; i < 3000; i++) s += [i, { i }, "k" + i].length; } catch (e) { thrown++; }
}
console.log("errors while the data is kept", thrown <= 2);

const cell = new Int32Array(new SharedArrayBuffer(8));
(async () => {
  for (let round = 0; round < 6; round++) {
    let last;
    held.length = 0;
    try {
      for (let i = 0; limited || i < 9; i++) last = Atomics.waitAsync(cell, 0, 0).value;
    } catch (e) {
      last ??= "ok";
    }
    Atomics.notify(cell, 0);
    console.log("waiters", await last);
  }
})();
