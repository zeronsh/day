import * as statically from './lib/counter.mjs';
const p = import('./lib/counter.mjs');
console.log(p instanceof Promise, p !== import('./lib/counter.mjs'));
console.log(await p === statically);
const order = [];
const q = import('./lib/logs.mjs').then((ns) => order.push('loaded ' + ns.value));
order.push('sync');
await q;
console.log(order.join(), globalThis.logged);
for (let i = 0; i < 2; i++) {
  try { await import('./lib/throws.mjs'); } catch (e) { console.log(e.message, globalThis.throwCount); }
}
try { await import({ toString() { throw new RangeError('spec'); } }); } catch (e) { console.log(e.name, e.message); }
try { await import('./lib/counter.mjs', 1); } catch (e) { console.log(e.name); }
try { await import('./lib/counter.mjs', { with: { type: 1 } }); } catch (e) { console.log(e.name); }
const thenable = await import('./lib/thenable.mjs');
console.log(thenable);
const [x, y] = await Promise.all([import('./lib/tla.mjs'), import('./lib/tla.mjs')]);
console.log(x === y, x.done);
console.log(await (0, eval)('import("./lib/star_3.mjs")').then(() => 'eval ok', () => 'eval fail'));
