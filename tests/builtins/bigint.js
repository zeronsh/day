let seed = 12345n;
const mask = (1n << 64n) - 1n;
function limb() {
  seed = (seed * 6364136223846793005n + 1442695040888963407n) & mask;
  return seed ^ (seed >> 29n);
}
function wide(limbs) {
  let x = 0n;
  for (let i = 0; i < limbs; i++) x = (x << 64n) | limb();
  return limb() & 1n ? -x : x;
}
let failures = 0;
function check(name, ok) { if (!ok && failures++ < 10) console.log("FAIL " + name); }

for (const [n, m] of [[1, 1], [2, 1], [3, 2], [9, 4], [40, 40], [70, 33], [150, 60], [260, 130], [300, 7]]) {
  for (let round = 0; round < 8; round++) {
    const a = wide(n), b = wide(m), c = wide(m);
    check("divide " + n, (a / b) * b + (a % b) === a);
    check("distribute " + n, a * (b + c) === a * b + a * c);
    check("square " + n, (a + b) * (a + b) === a * a + 2n * a * b + b * b);
    check("exact quotient " + n, (a * b) / b === a);
    check("or " + n, (a | b) === a + b - (a & b));
    check("xor " + n, (a ^ b) === (a | b) - (a & b));
    check("not " + n, ~a === -a - 1n);
    check("shift " + n, (a << 77n) >> 77n === a);
    check("decimal " + n, BigInt(String(a)) === a);
    check("hex " + n, BigInt("0x" + (a < 0n ? -a : a).toString(16)) === (a < 0n ? -a : a));
    check("wrap " + n, BigInt.asIntN(65, a) === BigInt.asIntN(65, BigInt.asUintN(65, a)));
  }
}
console.log("failures " + failures);

const edges = [0n, 1n, 7n, 64n, (1n << 63n) - 1n, 1n << 63n, mask, 1n << 64n, (1n << 128n) - 1n];
const ops = {
  "+": (a, b) => a + b, "-": (a, b) => a - b, "*": (a, b) => a * b, "/": (a, b) => a / b, "%": (a, b) => a % b,
  "&": (a, b) => a & b, "|": (a, b) => a | b, "^": (a, b) => a ^ b,
};
for (const [name, op] of Object.entries(ops)) {
  for (const x of edges) {
    for (const a of [x, -x]) {
      console.log(name + " " + a + ": " + edges.flatMap((y) => [y, -y]).map((b) => {
        try { return String(op(a, b)); } catch (e) { return e.name; }
      }).join(" "));
    }
  }
}
for (const s of [0n, 1n, 63n, 64n, 65n, 130n]) {
  console.log(s + ": " + edges.flatMap((x) => [x << s, -x << s, x >> s, -x >> s, x << -s, -x >> -s]).join(" "));
}
for (const f of [0, 0.5, -0.5, 2 ** 53, 2 ** 64, -(2 ** 64), 1e300, Infinity, -Infinity, NaN]) {
  console.log(f + ": " + edges.map((x) => [x < f, x == f, x > f, -x < f, -x == f].map(Number).join("")).join(" "));
}
console.log([(1n << 53n) + 1n, (1n << 54n) + 3n, (1n << 1024n) - (1n << 970n), (1n << 1024n) - (1n << 970n) - 1n].map(Number).join(" "));
console.log((3n ** 400n).toString(), (-(7n ** 90n)).toString(36), (2n ** 200n).toString(2).length);
