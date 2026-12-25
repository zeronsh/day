const statics = { Object, Array, String, Number, Math, JSON, Reflect, Symbol, BigInt, Map, Set, Promise, Date, RegExp, ArrayBuffer, Iterator };
const made = new Map();
const direct = (name, n) => {
  const key = name + n; let f = made.get(key); if (f) return f;
  const ps = ["a", "b", "c", "d"].slice(0, n), m = /^(?:(\w+)\.prototype)\.(Symbol\((.*)\)|\w+)$/.exec(name), st = /^(\w+)\.(Symbol\((.*)\)|\w+)$/.exec(name);
  const mem = (x) => x[3] ? `[${x[3]}]` : "." + x[2];
  if (m) f = new Function("t", ...ps, `return t${mem(m)}(${ps});`); else if (st && statics[st[1]]) f = new Function("t", ...ps, `return ${st[1]}${mem(st)}(${ps});`); else f = null;
  made.set(key, f); return f;
};
const done = new Set();
for (const [name] of targets) {
  if (!part(name) || local.test(name) || /^(get|set|new) |_proto_|define|setPrototypeOf|freeze|seal|prevent/.test(name)) continue;
  const short = name.replace(/^\w+\.prototype\./, "p.");
  if (done.has(short)) continue;
  done.add(short);
  for (const t of names) row(name, t, function* () {
    for (const l of lists) { const f = fits(name, t, l) && direct(name, l.length); if (f) { const args = l.map((x) => reps[x]()); yield [l.join(), (me) => { const r = f(me, ...args); return [r, args[0]]; }]; } }
  });
}
