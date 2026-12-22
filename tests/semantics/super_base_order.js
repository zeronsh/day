const log = [];
class Base {}
const first = { set p(v) { log.push(`first ${v}`); }, get p() { log.push('get first'); return 1; } };
const second = { set p(v) { log.push(`second ${v}`); }, get p() { log.push('get second'); return 2; } };
const o = {
  __proto__: first,
  swap(v) { Object.setPrototypeOf(o, Object.getPrototypeOf(o) === first ? second : first); return v; },
  name() { super.p = this.swap(1); },
  key(k) { super[k] = this.swap(2); },
  keyRuns(k) { super[this.swap(k)] = 3; },
  local(v) { super.p = v; },
  compound() { super.p += this.swap(4); },
  logical() { super.q ??= this.swap(5); },
  update() { return super.p++; },
  pattern() { [super.p = this.swap(6)] = []; },
  inner() { (() => { super.p = this.swap(7); })(); },
  toKey() { let n = 0; super[{ toString() { n++; return 'p'; } }] += 1; return n; },
};
for (const name of ['name', 'key', 'keyRuns', 'local', 'compound', 'logical', 'update', 'pattern', 'inner', 'toKey']) {
  Object.setPrototypeOf(o, first);
  delete o.q;
  log.length = 0;
  console.log(name, o[name]('p'), log.join(), Object.getPrototypeOf(o) === first);
}
const bare = { set(v) { super.p = v(); }, get() { return super.p; } };
Object.setPrototypeOf(bare, null);
let ran = false;
for (const f of [() => bare.get.call(bare), () => bare.set.call(bare, () => { ran = true; })]) {
  try { f(); console.log('no error'); } catch (e) { console.log(e.name, ran); }
}
const live = new Set([1, 2, 3]);
const asked = [];
const rest = live.difference({ size: 9, has(v) { asked.push(v); live.clear(); live.add(8); return v === 2; }, keys() {} });
console.log([...rest], asked, [...live]);
const buffer = new ArrayBuffer(16);
try { new DataView(buffer, 8, { valueOf() { buffer.transfer(); return 8; } }); } catch (e) { console.log(e.name); }
for (const code of ['[f() = 1] = x', '[(f()) = 1] = x', '({ a: f() = 1 } = x)', '[[f() = 1]] = x', 'for ([f() = 1] of x);', '[f()] = x', '[a = 1, (a.b) = 2] = x']) {
  try { Function(code); console.log(code, 'parses'); } catch (e) { console.log(code, e.name); }
}
