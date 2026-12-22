import inc, { count, total, step, late, setLate, Box } from './lib/counter.mjs';
import * as ns from './lib/counter.mjs';
console.log(count, total, step, late);
inc(); inc();
console.log(count, total, ns.count, ns.total, ns.default === inc);
setLate('changed');
console.log(late, ns.late);
function reader() { let s = 0; for (let i = 0; i < 100; i++) { inc(); s += count + step; } return s; }
console.log(reader(), reader(), count);
console.log(new Box(7).get(), new ns.Box(8).get());
for (const f of [() => { count = 1; }, () => { count++; }, () => { ns.count = 1; }, () => { delete ns.count; }, () => { inc = 0; }]) {
  try { f(); console.log('no error'); } catch (e) { console.log(e.constructor.name); }
}
console.log(ns.missing, 'missing' in ns, typeof ns.missing);
export let own = 1;
export function bump() { own += 1; return own; }
import { own as mine, bump as again } from './live.mjs';
again(); again();
console.log(own, mine, typeof this);
