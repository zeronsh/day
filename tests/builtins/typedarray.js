let seed = 12345;
const random = (n) => (seed = (Math.imul(seed, 1103515245) + 12345) >>> 0) % n;
let hash = 0;
const mix = (text) => { for (let i = 0; i < text.length; i++) hash = (Math.imul(hash, 31) + text.charCodeAt(i)) | 0; };
const flush = (name) => { console.log(name, hash); hash = 0; };
const numeric = [Int8Array, Uint8Array, Uint8ClampedArray, Int16Array, Uint16Array, Int32Array, Uint32Array, Float32Array, Float64Array];
const odd = [0, -0, NaN, Infinity, -Infinity, 0.5, 1.5, 254.5, 255.5, -1, 2 ** 31, 2 ** 32 + 7, 2 ** 53, -(2 ** 63), 2 ** 64 + 4096, 1e300];
const value = () => (random(4) ? random(1000) - 500 + (random(3) ? 0 : 0.5) : odd[random(odd.length)]);
const sizes = [0, 1, 2, 3, 7, 15, 16, 17, 31, 33, 64, 100, 127, 129, 300, 700];
for (const A of numeric) {
  for (const n of sizes) {
    const source = Array.from({ length: n }, value);
    const a = new A(source);
    mix(a.join());
    for (const B of numeric) mix(new B(a).join());
    mix(a.toReversed().join());
    mix(a.toSorted().join());
    mix(a.toSorted((x, y) => y - x).join());
    mix(a.slice(random(n + 1), random(n + 1)).join());
    const needle = n ? a[random(n)] : 0;
    mix([a.indexOf(needle), a.lastIndexOf(needle), a.includes(needle), a.indexOf(needle, 5), a.includes(NaN), a.indexOf(0.25)].join());
    mix(a.slice().fill(value(), random(n + 1), random(n + 1)).join());
    mix(a.slice().copyWithin(random(n + 1), random(n + 1), random(n + 1)).join());
    const bytes = new ArrayBuffer(4096);
    const wide = new Float64Array(bytes, 0, 100), narrow = new A(bytes, 8 * random(20), 100);
    for (let i = 0; i < 100; i++) wide[i] = random(100);
    narrow.set(wide);
    mix(narrow.join());
  }
  flush(A.name);
}
for (const A of [BigInt64Array, BigUint64Array]) {
  for (const n of sizes) {
    const a = A.from({ length: n }, () => (BigInt(random(1e9)) - 500000000n) * BigInt(random(1e9)) * BigInt(random(1e4)));
    mix(a.join());
    mix(a.toSorted().join());
    mix(a.toReversed().join());
    mix(String(n ? a.indexOf(a[random(n)]) : a.indexOf(0n)));
  }
  flush(A.name);
}
for (const n of sizes) {
  const view = new DataView(new ArrayBuffer(n + 16), random(8));
  for (let i = 0; i < n; i++) view.setFloat64(random(view.byteLength - 7), value(), !!random(2));
  mix([view.getInt32(0), view.getUint16(1, true), view.getInt8(3), view.getBigUint64(0), view.getFloat32(2)].join());
}
flush("DataView");
const resizable = new ArrayBuffer(8, { maxByteLength: 4096 });
const tracking = new Uint16Array(resizable, 2), fixed = new Uint8Array(resizable, 4, 4);
for (const size of [8, 6, 1, 4096, 100, 3, 8]) {
  resizable.resize(size);
  tracking.fill(size);
  mix([tracking.length, tracking.byteOffset, fixed.length, fixed.byteOffset, fixed.join()].join());
}
flush("resizable");
const late = new Int8Array(new ArrayBuffer(0, { maxByteLength: 1 }));
late[0] = { valueOf() { late.buffer.resize(1); return 100; } };
console.log(late.length, late[0]);
