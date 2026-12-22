const values = [0, -0, 1, -1, 2, 3, 7, -7, 10, 2147483647, -2147483648, 4294967295, 0.1, -0.5, 1e308, 5e-324, -5e-324, 1.7976931348623157e308, 2.2250738585072014e-308, Infinity, -Infinity, NaN, "6", " 9 ", "x", null, undefined, true, { valueOf: () => 5 }, [], [8]];
const show = (x) => Object.is(x, -0) ? "-0" : String(x);
const by = (d) => d;
const divide = [
  [2, (x) => x / 2], [-2, (x) => x / -2], [4, (x) => x / 4], [1, (x) => x / 1], [-1, (x) => x / -1], [0.5, (x) => x / 0.5], [0.25, (x) => x / 0.25],
  [1024, (x) => x / 1024], [4294967296, (x) => x / 4294967296], [2 ** 1022, (x) => x / 4.49423283715579e307], [2 ** 1023, (x) => x / 8.98846567431158e307],
  [2 ** -1022, (x) => x / 2.2250738585072014e-308], [5e-324, (x) => x / 5e-324], [0, (x) => x / 0], [3, (x) => x / 3], [10, (x) => x / 10],
];
for (let round = 0; round < 3; round++) {
  const lines = divide.map(([d, f]) => {
    const row = values.map((v) => f(v));
    values.forEach((v, i) => { const plain = v / by(d); if (!Object.is(plain, row[i])) throw new Error(show(v) + " / " + d + " gave " + show(row[i])); });
    return row.map(show).join();
  });
  if (round === 2) console.log(lines.join("\n"));
}
const list = [10, 20, 30, 40, 50];
let low = 0, high = 4;
console.log(list[(low + high) / 2], list[high / 2 / 2], list[3 / 2], (7.5 * high) / 2 + 1, high /= 2, high);
let sum = 0; for (let i = 0; i < 100; i++) sum += ((i + 0.5) * (i + 1)) / 2 / 3 / 4; console.log(sum);
for (const f of [() => 10n / 2, () => Symbol() / 2, () => ({ valueOf() { throw new RangeError("v"); } }) / 2]) try { f(); } catch (e) { console.log(e.name, e.message); }
