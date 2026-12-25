const kinds = [Int8Array, Uint8Array, Uint8ClampedArray, Int16Array, Uint16Array, Int32Array, Uint32Array, Float16Array, Float32Array, Float64Array, BigInt64Array, BigUint64Array];
const big = (K) => K === BigInt64Array || K === BigUint64Array;
let sum = 0, checked = 0;
function mix(bytes) { for (let i = 0; i < bytes.length; i++) sum = (Math.imul(sum, 31) + bytes[i]) | 0; checked++; }
function within(K, n, at, work) {
  const bytes = new Uint8Array(n * K.BYTES_PER_ELEMENT + 80).fill(165), from = 8 * at;
  try { work(new K(bytes.buffer, from, n)); } catch (e) { sum = (sum + e.name.length) | 0; }
  mix(bytes);
}
const lengths = [0, 1, 2, 3, 4, 5, 7, 8, 9, 12, 15, 16, 17, 23, 31, 32, 33, 47, 63, 65, 100];
for (const K of kinds) {
  const start = sum, value = (x) => (big(K) ? BigInt(Math.trunc(x)) : x);
  for (const n of lengths) for (const at of [0, 1, 3]) {
    within(K, n, at, (v) => v.set(Array.from({ length: n }, (_, i) => value(i * 3 - 7))));
    within(K, n, at, (v) => v.set(Array.from({ length: n }, (_, i) => value(i * 1.25))));
    within(K, n, at, (v) => v.set(Array.from({ length: n + 1 }, (_, i) => value(i)), 0));
    within(K, n, at, (v) => v.set(Array.from({ length: n >> 1 }, (_, i) => value(i)), 1));
    within(K, n, at, (v) => v.fill(value(77), 1));
    within(K, n, at, (v) => v.fill(value(77), 0, -1));
    within(K, n, at, (v) => { v.set(Array.from(v, (x, i) => value(i))); v.copyWithin(1, 0); });
    within(K, n, at, (v) => { v.set(Array.from(v, (x, i) => value(i))); v.copyWithin(0, 2, -1); });
    within(K, n, at, (v) => { v.set(Array.from(v, (x, i) => value(i * 7 % 11))); v.reverse(); });
    within(K, n, at, (v) => { v.set(Array.from(v, (x, i) => value(i * 7 % 11))); v.sort(); });
    within(K, n, at, (v) => { v.set(Array.from(v, (x, i) => value(i * 7 % 11))); v.sort((a, b) => (a < b ? 1 : a > b ? -1 : 0)); });
    for (const F of kinds) if (big(F) === big(K)) within(K, n, at, (v) => v.set(F.from({ length: n }, (_, i) => (big(F) ? BigInt(i * 5) : i * 5))));
    within(K, n, at, (v) => { if (n > 2) v.set(new (K === Uint8Array ? Int8Array : K)(v.buffer, v.byteOffset, n - 2), 2); });
  }
  print(K.name, checked, sum - start | 0);
}
for (const chars of [1, 2, 3, 4, 5, 8, 9, 16, 17, 24, 25, 60]) for (const n of [0, 1, 2, 3, 6, 11, 12, 13, 23, 24, 25, 28, 47, 48, 49, 52, 99, 100, 200]) {
  const text = "Zm9v".repeat(chars), told = [];
  for (const [how, given] of [["setFromBase64", text], ["setFromBase64", text + "Zg=="], ["setFromBase64", text + "Zm8"], ["setFromBase64", text + "!"], ["setFromBase64", " " + text], ["setFromBase64", text + "Z"], ["setFromHex", "f6".repeat(chars * 2)], ["setFromHex", "f6".repeat(chars * 2) + "gg"]]) if (n !== chars * 3 || !/[!Z]$/.test(given))
    within(Uint8Array, n, 1, (v) => { const { read, written } = v[how](given); told.push(read, written); });
  if (n === 100) print(chars, told.join(), checked, sum);
}
