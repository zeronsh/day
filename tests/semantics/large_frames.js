const COUNT = 60000;
const names = Array.from({ length: COUNT }, (_, i) => "v" + i);
const open = "let s = 0, " + names.map(n => n + " = d").join() + ";";
const sum = names.map(n => n + " += 1").join(";") + "; s += v9;";
const caller = access => new Function("f", "o", "d", `${open} if (d > 0) f(f, o, d - 1); else ${access}; ${sum} return s`);
const pad = (n, f) => n > 0 ? pad(n - 1, f) : f();
const outcome = f => { try { return typeof f(); } catch (e) { return e instanceof RangeError ? "number" : String(e); } };

const holder = Object.defineProperty({}, "x", {
  get: new Function(`const d = 1; ${open} ${sum} return s`),
  set: new Function("d", `${open} ${sum}`),
});
for (const access of ["s += o.x", "o.x = 2"]) {
  const run = caller(access);
  for (let i = 0; i < 3; i++) run(run, holder, 0);
  const seen = new Set();
  for (let depth = 5; depth < 8; depth++) seen.add(outcome(() => run(run, holder, depth)));
  for (let n = 1000; n < 6000; n += 1000) seen.add(outcome(() => pad(n, () => run(run, holder, 6))));
  console.log(access, [...seen].join());
}

const generator = new Function(`return function* () { const d = 1; ${open} ${sum} yield s; }`)();
const next = new Function("g", `return g.next(${"1,".repeat(COUNT)}).value`);
for (let i = 0; i < 3; i++) outcome(() => next(generator()));
const seen = new Set();
for (let n = 36000; n < 45000; n += 1500) { const g = generator(); seen.add(outcome(() => pad(n, () => next(g)))); }
console.log("next", [...seen].join());
