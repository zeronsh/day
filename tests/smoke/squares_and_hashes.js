const values = [0, -0, 1, -1, 2, 3.5, -2.25, 46341, -46341, 2147483647, -2147483648, 4294967295, 2654435761, 1e17, 4611686018427387904, 9223372036854775807, -4611686018427387000, 1e300, 5e-324, NaN, Infinity, -Infinity, "7", "x", null, undefined, true, { valueOf() { return 9 } }];
const shown = v => Object.is(v, -0) ? "-0" : String(v);
const square = x => x ** 2, power = x => Math.pow(x, 2), both = (x, y) => Math.imul(x, y);
let lines = [];
for (const v of values) {
  lines.push([square(v), power(v), Math.pow(v, "2"), Math.pow(v), Math.pow(v, 2, 3), v ** 3].map(shown).join(" "));
  lines.push(values.map(w => shown(both(v, w))).join(" "));
}
const big = x => { try { return String(x ** 2n) } catch (e) { return e.name } };
lines.push(big(12n), big(12), Math.imul(5), Math.imul(), Math.imul(3, 4, 5));
try { lines.push(power(2n)) } catch (e) { lines.push(e.name) }
try { lines.push(both(2n, 3)) } catch (e) { lines.push(e.name) }
try { lines.push(square(Symbol())) } catch (e) { lines.push(e.name) }
for (let i = 0; i < 3; i++) { let x = i + 0.5; x = x ** 2 + 1; lines.push(x); let y = 3; y **= 2; lines.push(y) }
console.log(lines.join("\n"));
