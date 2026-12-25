const log = [];
function source(n, answers) {
  let i = 0;
  return {
    [Symbol.iterator]() { return this; },
    next(v) {
      log.push("n" + i + (v === undefined ? "" : v));
      const at = i++;
      let reads = 0;
      return {
        get done() { log.push("d"); reads++; const a = answers && answers(at, reads); return a === undefined ? at >= n : a; },
        get value() { log.push("v"); return at; },
      };
    },
    return(v) { log.push("r"); return { get done() { log.push("rd"); return true; }, value: v }; },
    throw(e) { log.push("t"); return { get done() { log.push("td"); return false; }, value: e }; },
  };
}
function* first(s) { yield "own"; const r = yield* s; log.push("=" + r); yield "after"; return "one"; }
function* second(s) { try { const r = yield* first(s); log.push("=" + r); } catch (e) { log.push("c2" + e); yield* s; } finally { log.push("f2"); } return "two"; }
function* third(s) { try { return yield* second(s); } catch (e) { log.push("c3" + e); yield "caught"; } finally { log.push("f3"); } }
const shown = (r) => (Object.getOwnPropertyDescriptor(r, "done").get ? "raw" : r.done + ":" + r.value);
function drive(name, make, steps) {
  log.length = 0;
  const g = make(), out = [];
  for (const [how, v] of steps) { try { out.push(shown(g[how](v))); } catch (e) { out.push("!" + (e.name ?? e)); } }
  console.log(name, out.join(" "), "|", log.join(" "));
}
const nexts = (n) => Array.from({ length: n }, (_, i) => ["next", i]);
for (const [level, f] of [[1, first], [2, second], [3, third]]) {
  drive(level + " plain", () => f(source(3)), nexts(8));
  drive(level + " ends for an outer level", () => f(source(9, (at, reads) => (at === 2 && reads === 2 ? true : undefined))), nexts(9));
  drive(level + " throws for an outer level", () => f(source(4, (at, reads) => { if (at === 1 && reads === 2) throw "no"; })), nexts(9));
  drive(level + " return", () => f(source(5)), [...nexts(3), ["return", 7], ...nexts(2)]);
  drive(level + " throw", () => f(source(5)), [...nexts(3), ["throw", 7], ...nexts(2)]);
}
{
  log.length = 0;
  const s = source(6), inner = first(s), outer = (function* () { yield* inner; })();
  outer.next(); outer.next();
  console.log(shown(inner.next()), shown(outer.next()), shown(inner.next()), shown(outer.next()), log.join(" "));
}
{
  log.length = 0;
  const seen = [];
  for (const x of third(source(4))) seen.push(x);
  console.log(seen.join(), log.join(" "));
  log.length = 0;
  console.log([...second(source(3))].join(), log.join(" "));
  log.length = 0;
  const [a, b, c] = third(source(9));
  console.log(a, b, c, log.join(" "));
}
{
  let g;
  const s = { [Symbol.iterator]() { return this; }, next() { return { get done() { try { g.next(); } catch (e) { log.push(e.name); } return false; }, value: 1 }; } };
  log.length = 0;
  g = second(s);
  g.next(); g.next(); g.next();
  console.log(log.join(" "));
}
function* deep(n, s) { if (n) yield* deep(n - 1, s); else { yield 0; yield* s; } }
{
  log.length = 0;
  const g = deep(20, source(3));
  let n = 0;
  while (!g.next().done && n < 50) n++;
  console.log(n, log.filter((x) => x === "d").length);
}
