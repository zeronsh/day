const constants = ['2', '0.1', '-0', '1e300', '"z"', '""', '"7"', '3n', 'null', 'undefined', 'true', 'NaN'];
const values = [0, 1, -3, 2147483647, 0.5, -0, 1e308, NaN, Infinity, '4', 'q', 5n, null, undefined, false, { valueOf() { return 6; } }, []];
const operators = ['+', '-', '*', '/'];
const text = v => typeof v === 'string' ? "'" + v + "'" : Object.is(v, -0) ? '-0' : typeof v === 'bigint' ? v + 'n' : String(v);
function hash(h, s) {
  for (let i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 16777619);
  return h >>> 0;
}
function run(name, source) {
  const f = Function('a', 'b', 'c', source);
  let h = 2166136261, thrown = 0;
  for (let round = 0; round < 2; round++) {
    for (const a of values) for (const b of values) for (const c of /\bc\b/.test(name) ? values : [0]) {
      let out;
      try { out = text(f(a, b, c)); } catch (e) { out = e.name; thrown++; }
      h = hash(h, out + ';');
    }
  }
  print(name, h, thrown);
}
for (const p of operators) for (const q of operators) {
  run(`(a ${p} b) ${q} c`, `return (a ${p} b) ${q} c;`);
  run(`c ${q} (a ${p} b)`, `return c ${q} (a ${p} b);`);
  run(`c ${q}= a ${p} b`, `let x = c; x ${q}= a ${p} b; return x;`);
  for (const k of constants) {
    run(`(a ${p} b) ${q} ${k}`, `return (a ${p} b) ${q} ${k};`);
    run(`${k} ${q} (a ${p} b)`, `return ${k} ${q} (a ${p} b);`);
    run(`(a ${p} 1.5) ${q} ${k}`, `return (a ${p} 1.5) ${q} ${k};`);
    run(`loop x ${p} 1.5 ${q} ${k}`, `let x = a; for (let i = 0; i < 3; i++) { x = x ${p} 1.5; x = x ${q} ${k}; } return x;`);
  }
}
function joined(a) { return a * 1.5 + 'z'; }
print(joined(2), joined(1), joined(Infinity), joined(NaN), joined(-0));
function template(a, b) { return `${a / b}px` + (a - 0.5) + 'px'; }
print(template(1, 3), template(6, 3), template(0, -1));
