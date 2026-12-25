const p = typeof print === "function" ? print : console.log;
const log = [];
const source = (own) => ({ [Symbol.iterator]() { let i = 0; const it = { next() { const at = i++; log.push("n"); return { get done() { log.push("d"); return at > 4; }, get value() { log.push("v" + at); return at; } }; }, return() { log.push("r"); return {}; } }; return own ? Object.setPrototypeOf(it, Iterator.prototype) : it; } });
for (const own of [false, true]) for (const [name, f] of Object.entries({
  dropped: (s) => Iterator.from(s).drop(2).take(1).toArray(),
  passed(s) { const [, a, , ...b] = Iterator.from(s); return [a, b]; },
  twice(s) { const [, , a] = Iterator.from({ next: Iterator.from(s).next.bind(Iterator.from(s)) }); return a; },
  assigned(s) { let a; [, a] = Iterator.from(s); return a; },
  mapped: (s) => Iterator.from(s).map((x) => x * 2).drop(1).next(),
  all: (s) => Iterator.from(s).drop(9).next(),
  endless: (s) => Iterator.from(s).drop(Infinity).next(),
  delegated: (s) => (function* () { yield* s; })().drop(2).take(1).toArray(),
  passedOn(s) { const [, a, , b] = (function* () { yield* s; })(); return [a, b]; },
  generated: () => (function* () { yield 1; yield 2; yield 3; })().drop(1).toArray(),
})) { const r = JSON.stringify(f(source(own))); p(name, own, r, log.splice(0).join("")); }
