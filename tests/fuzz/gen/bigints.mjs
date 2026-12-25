const SPECIAL = ["0000000000000000", "0000000000000001", "ffffffffffffffff", "fffffffffffffffe", "8000000000000000", "7fffffffffffffff", "0000000100000000", "00000000ffffffff", "ffffffff00000000", "0000000000000002", "0000000000000003", "000000000000000a"];
const TWICE = ["a + b", "a - b", "b - a", "a * b", "a & b", "a | b", "a ^ b", "a < b", "a == b", "b && a / b", "b && a % b", "a && b / a", "a && b % a"];
const ONCE = ["a * a", "-a", "~a", "a + 1n", "a - 1n", "a++ + a", "a << BigInt(COUNT)", "a >> BigInt(COUNT)", "-a >> BigInt(COUNT)", "BigInt.asIntN(COUNT, a)", "BigInt.asUintN(COUNT, a)", "a.toString(RADIX)", "BigInt(a.toString()) === a", "BigInt('0x' + (a < 0n ? -a : a).toString(16))", "Number(a)", "a < Number(a)", "a > Number(a)", "a == Number(a)", "new BigInt64Array([a])[0]", "new BigUint64Array([a])[0]", "BigInt.asUintN(64, a) * BigInt.asUintN(64, a)", "a.toLocaleString().length", "a ** 3n"];

function limbs(r, n) {
  return `0x${r.list(n, () => (r.chance(0.6) ? r.pick(SPECIAL) : r.u32().toString(16).padStart(8, "0") + r.u32().toString(16).padStart(8, "0"))).join("")}n`;
}

export function bigints(r) {
  const size = () => r.weighted([[8, r.range(1, 5)], [3, r.range(6, 20)], [1, r.range(30, 140)]]), out = [];
  for (let i = 0; i < 18; i++) {
    const n = size(), m = r.chance(0.5) ? n : size(), x = limbs(r, n), y = limbs(r, m);
    const [a, b] = r.pick([[x, y], [x, y], [`${x} * ${y}`, y], [`${x} * ${y} - 1n`, y], [`${x} * ${y} + ${y} - 1n`, y], [x, `${x} >> ${r.int(70)}n`], [`${y} * ${r.range(1, 9)}n - ${r.int(3)}n`, y], [`(${x} << ${r.int(200)}n) - 1n`, `(1n << ${r.int(200)}n) - 1n`]]);
    const shown = (e) => `P(${i}, ${JSON.stringify(e)}, T(() => ${e}));`;
    out.push(`{ let a = ${r.chance(0.3) ? "-" : ""}(${a}), b = ${r.chance(0.3) ? "-" : ""}(${b});`, ...TWICE.map(shown), ...r.some(ONCE, 0.4).map((e) => shown(e.replace("COUNT", r.pick([r.int(70), r.int(300), 64, 128])).replace("RADIX", r.range(2, 36)))), `if (b) P(a / b * b + a % b === a); }`);
  }
  return out.join("\n");
}
