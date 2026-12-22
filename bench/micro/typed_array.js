function main() {
  const n = 4096;
  const f = new Float64Array(n);
  const u8 = new Uint8Array(n);
  const i32 = new Int32Array(n);
  for (let i = 0; i < n; i++) f[i] = i / 2;
  let sum = 0;
  for (let round = 0; round < 950; round++) {
    for (let i = 0; i < n; i++) {
      u8[i] = i + round;
      i32[i] = i32[i] + u8[i];
      f[i] = f[i] * 0.5 + i32[i];
    }
  }
  for (let i = 0; i < n; i++) sum += f[i] + i32[i];
  const view = new DataView(new ArrayBuffer(64));
  for (let i = 0; i < 400000; i++) {
    view.setUint32((i & 7) * 4, i, true);
    sum += view.getUint16((i & 7) * 4, true);
  }
  const copy = new Uint8Array(u8.buffer, 16, 1024).slice();
  copy.set(u8.subarray(0, 100), 50);
  copy.sort();
  return Math.round(sum) + copy[512];
}

const expected = 14395052880;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
