const edge = [0n, 1n, -1n, 2n, -2n, (1n << 63n) - 1n, 1n << 63n, -(1n << 63n), (1n << 64n) - 1n, -((1n << 64n) - 1n), 1n << 64n, -(1n << 64n), (1n << 64n) + 1n, 1n << 128n];
const out = [];
for (const a of edge) {
  let up = a, down = a;
  const oldUp = up++, oldDown = down--;
  out.push([up, down, oldUp === a, oldDown === a, -a, ~a, -(-a) === a, ~~a === a, up - 1n === a, down + 1n === a, typeof up].join());
}
console.log(out.join("\n"));
for (const a of edge) {
  let row = "";
  for (const b of edge) {
    const values = [a < b, a <= b, a > b, a >= b, a == b, a != b, a === b, a !== b];
    const jumps = [a < b ? 1 : 0, a <= b ? 1 : 0, a > b ? 1 : 0, a >= b ? 1 : 0, a == b ? 1 : 0, a != b ? 1 : 0, a === b ? 1 : 0, a !== b ? 1 : 0];
    const negated = [!(a < b) ? 0 : 1, !(a <= b) ? 0 : 1, !(a > b) ? 0 : 1, !(a >= b) ? 0 : 1];
    if (!(a < b)) { if (jumps[0]) row += "!"; }
    if (values.some((v, i) => +v !== jumps[i]) || negated.some((v, i) => v !== jumps[i])) row += "?";
    row += jumps.reduce((n, bit) => n * 2 + bit, 0).toString(16) + " ";
  }
  console.log(row);
}
console.log(-0n === 0n, Object.is(-0n, 0n), 1n < 2, 2n > "1", 1n == 1, 1n === 1, 1n == "1", 1n < NaN, 1n != true, 1n == undefined);
const run = (f) => { try { return String(f()); } catch (e) { return e.name; } };
console.log(run(() => +1n), run(() => 1n < Symbol()), run(() => { let s = Symbol(); s++; }), run(() => { let o = { valueOf: () => 5n }; const old = o++; return [typeof old, o].join(); }), run(() => { let u; return [u++, u].join(); }), run(() => { let s = "7"; return [typeof s++, s].join(); }));
const text = ["ab", "abc", "ab" + String.fromCharCode(99), "", "abd"];
console.log(text.map((x) => text.map((y) => [x === y, x == y, x !== y, x < y, x >= y].map(Number).join("")).join(" ")).join("\n"));
let made = [];
for (let i = -3n; i < 200000n; i++) if (i % 50000n === 0n) made.push(i);
console.log(made.join());
