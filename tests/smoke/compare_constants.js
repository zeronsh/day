const values = [0, 1, -1, 0.5, 70000, 70001, 69999.5, NaN, Infinity, -Infinity, '70000', 'b', '', 'a', null, undefined, true, 70000n, 70001n, -5n, { valueOf: () => 70001 }, [70000], -0, 2 ** 31, -(2 ** 31)]
function numbers(x) {
  let s = ''
  if (x < 70000) s += 'a'; else s += 'A'
  if (x <= 70000) s += 'b'; else s += 'B'
  if (x > 70000) s += 'c'; else s += 'C'
  if (x >= 70000) s += 'd'; else s += 'D'
  if (!(x < 70000)) s += 'e'; else s += 'E'
  if (!(x <= 70000)) s += 'f'; else s += 'F'
  if (!(x > 70000)) s += 'g'; else s += 'G'
  if (!(x >= 70000)) s += 'h'; else s += 'H'
  return s
}
function loops(x) {
  let s = 0
  do { s++; x += 0.25 } while (x < 0.75)
  do { s++; x -= 0.25 } while (x > -0.75)
  do { s++; x += 0.25 } while (x <= 0.75)
  do { s++; x -= 0.25 } while (x >= -0.75)
  while (x < 2.5 && x >= -100.5) { s++; x += 0.5 }
  return s
}
function texts(x) {
  let s = ''
  if (x < 'b') s += 'a'; else s += 'A'
  if (x <= 'b') s += 'b'; else s += 'B'
  if (x > 'b') s += 'c'; else s += 'C'
  if (x >= 'b') s += 'd'; else s += 'D'
  do { s += '.' } while (s.length < 8 && x > 'b')
  return s
}
function bigs(x) {
  let s = ''
  if (x < 70000n) s += 'a'; else s += 'A'
  if (x <= 70000n) s += 'b'; else s += 'B'
  if (x > 70000n) s += 'c'; else s += 'C'
  if (x >= 70000n) s += 'd'; else s += 'D'
  return s
}
for (let round = 0; round < 3; round++) for (const v of values) console.log(numbers(v), texts(v), bigs(v))
console.log(loops(0), loops(-3), loops(10))
try { numbers(Symbol()) } catch (e) { console.log(e.name) }
try { numbers({ valueOf() { throw 7 } }) } catch (e) { console.log(e) }
