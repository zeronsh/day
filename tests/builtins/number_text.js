let sum = 0;
const mix = (s) => { for (let i = 0; i < s.length; i++) sum = (Math.imul(sum, 31) + s.charCodeAt(i)) | 0; };
let x = 88172645;
const next = () => { x ^= x << 13; x ^= x >>> 17; x ^= x << 5; return x >>> 0; };
for (let i = 0; i < 20000; i++) {
  const m = next() * 2 ** (next() % 21), d = Number("1e" + next() % 24), v = (i & 1 ? -1 : 1) * m / d;
  const places = next() % 21;
  mix(String(v)); mix(JSON.stringify([v])); mix(v.toFixed(places)); mix([v, 1].join()); mix(JSON.stringify({ v, big: "k" }));
  mix(String(parseFloat(v)));
}
console.log(sum);
const list = [0.1, 1.5, 123.456, 1234567890.5, 99999999999999.98, 1234567890123456.7, 0.30000000000000004, 1e21, 1e-7, 123456789012345680000, 5e-324, 1.7976931348623157e308, 0.000001, 100.25, 10.01, 1.05, -2.5];
console.log(list.map(String).join(" "), JSON.stringify(list));
for (const v of [0, -0, 0.5, -0.5, 1.005, 1.45, 9.995, 0.0001, -0.0001, 999999.999, 1e20, 123.456, 4503599627370496.5, 1e-10, 7])
  console.log([0, 1, 2, 5, 10, 16, 17, 20].map((p) => v.toFixed(p)).join(" "));
console.log(Object.is(parseFloat(-0), 0), parseFloat(NaN), parseFloat(-Infinity), parseFloat(1e300), parseFloat(-1.5));
for (let i = -300; i < 300; i += 7) mix(String(i) + `${i * 1000003}` + [i, -i].join("|"));
console.log(sum, String(-2147483648), String(2147483647), Object.keys([0]).concat(Object.keys({ 300: 1, 70000: 1, 4294967295: 1 })).join());
{
  const out = [];
  let sum = 0;
  for (let i = 1; i < 4000; i += 13) for (const d of [2, 4, 8, 64, 1024, 32768, 65536, 1 << 20]) {
    const s = String(i / d) + String(-i * 12345.5) + String(i * 1e9 + 1 / d);
    for (let j = 0; j < s.length; j++) sum = (sum * 31 + s.charCodeAt(j)) | 0;
    if (+String(i / d) !== i / d) out.push(i / d);
  }
  console.log(sum, out.length, 0.5, 0.25, 0.1 + 0.2, 1.5e-7, 999999999999999.5, 99999999999999.875, 4503599627370495.5, 1 / 32768, 1 / 65536, 0.0000152587890625);
}
