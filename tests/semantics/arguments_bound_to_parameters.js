const show = a => JSON.stringify([...a]) + a.length;
function one(a) { const s = arguments; const x = [show(s), a]; s[0] = 'w'; x.push(a); a = 'back'; x.push(s[0], show(s)); return x; }
function three(a, b, c) { const s = arguments; b = b + 1; if (s.length > 1) s[0] = s[1]; c = 'c'; return [a, b, c, show(s), s[2], delete s[0], a = 4, s[0], show(s)]; }
function many(a, b, c, d, e, f, g, h, i) { arguments[8] = i; i++; h = arguments; return [a, i, h[8], h.length, h === arguments[7]]; }
function ten(a, b, c, d, e, f, g, h, i, j) { a = arguments.length; return [arguments[0], j, show([].slice.call(arguments, 1))]; }
function held(a, b) { const s = arguments; return [() => [a, b, s[0], s[1], s.length], v => { a = v; }, v => { s[1] = v; }]; }
function pass(a, b) { if (arguments.length === 0 || a === 'none') return pass; return three.apply(this, arguments); }
function writes() { arguments[0] = 'written'; return arguments; }
function given(a) { writes.apply(null, arguments); const r = [a]; const same = arguments; (x => { x[0] = 'aliased'; })(same); r.push(a); return r; }
const args = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
const seen = [];
for (let r = 0; r < 3; r++) for (const f of [one, three, many, ten, pass, given]) for (const n of [0, 1, 2, 3, 8, 9, 10, 11]) { let x; try { x = f(...args.slice(0, n)); } catch (e) { x = e.name; } seen.push(f.name + n + ':' + (typeof x == 'function' ? 'self' : JSON.stringify(x))); }
console.log(new Set(seen).size, seen.slice(0, 48).join('\n'));
const [read, first, second] = held(1, 2); first(5); second(6); console.log(read().join());
const [read1, f1, s1] = held(1); f1(7); s1(8); console.log(read1().join());
let sum = 0; const kept = [];
for (let i = 0; i < 80000; i++) { const h = held(i, { i }); if (i % 400 == 0) kept.push(h); const [a, b, c] = three(i, 1, 2); sum += a + b; }
for (const [i, h] of kept.entries()) { h[1]('n' + i); const v = h[0](); if (v[0] !== 'n' + i || v[2] !== v[0] || v[1].i !== i * 400 || v[3] !== v[1]) sum = NaN; }
console.log(sum, Object.getOwnPropertyDescriptor((function (a) { a = 3; return arguments; })(1), 0).value, Object.prototype.toString.call((function (a) { a = 1; return arguments; })(1)));

function binding(wanted, given) {
  const names = Array.from({ length: wanted }, (_, i) => 'p' + i).join();
  const values = Array.from({ length: given }, (_, i) => 't+"v' + i + '"').join();
  const f = new Function(`return function(${names}){const a=arguments;return [()=>[${names}].join(),a,[{t:1},{t:2}]]}`)();
  return new Function('f', 't', `return f(${values})`).bind(null, f);
}
const living = [];
let mistaken = 0;
for (let wanted = 0; wanted < 10; wanted++) {
  for (let given = 0; given < 10; given++) {
    const make = binding(wanted, given);
    for (let t = 0; t < 1500; t++) {
      living[(t * 7 + wanted) % 1009] = [make(t), t, wanted, given];
      const old = living[(t * 13) % 1009];
      if (!old) continue;
      const shown = Array.from({ length: old[3] }, (_, i) => old[1] + 'v' + i);
      const seen = Array.from({ length: old[2] }, (_, i) => shown[i]);
      if (old[0][0]() !== seen.join() || [].join.call(old[0][1]) !== shown.join()) mistaken++;
    }
  }
}
console.log(mistaken);
