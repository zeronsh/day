const Rx = require("rxjs");
const { map, filter, scan, mergeMap, switchMap, take, share, bufferCount, withLatestFrom, distinctUntilChanged, pairwise, debounceTime, auditTime, combineLatestWith, reduce, groupBy, toArray, tap, startWith, observeOn, concatMap, delay } = Rx;

module.exports = async function () {
  const clicks = new Rx.Subject(), prices = new Rx.Subject(), log = [];
  const shared = prices.pipe(filter((p) => p.ok), map((p) => ({ ...p, value: p.value * 1.1 })), share());
  shared.pipe(scan((best, p) => (p.value > best.value ? p : best), { value: 0 }), distinctUntilChanged(), take(500)).subscribe((p) => log.push(p.id));
  shared.pipe(pairwise(), map(([a, b]) => b.value - a.value), bufferCount(50), map((d) => d.reduce((s, x) => s + x, 0))).subscribe((s) => log.push(+s.toFixed(3)));
  clicks.pipe(withLatestFrom(shared), map(([c, p]) => c + p.id), startWith(0)).subscribe((v) => log.push(v));
  for (let i = 0; i < 12000; i++) { prices.next({ id: i, ok: i % 4 !== 0, value: (i * 7919) % 1000 }); if (i % 100 === 0) clicks.next(i); }
  show("ticker", log);
  const seen = await Rx.lastValueFrom(Rx.range(0, 6000).pipe(mergeMap((i) => Rx.of(i, i + 1).pipe(map((x) => x * 2), filter((x) => x % 3 !== 0))), groupBy((x) => x % 10), mergeMap((g) => g.pipe(reduce((s, x) => s + x, 0), map((s) => [g.key, s]))), toArray()));
  show("groups", seen);
  const virtual = new Rx.VirtualTimeScheduler(), times = [];
  Rx.interval(3, virtual).pipe(take(1500), combineLatestWith(Rx.interval(7, virtual).pipe(take(600))), switchMap(([a, b]) => Rx.of(a * b).pipe(delay(1, virtual))), auditTime(5, virtual), debounceTime(1, virtual), tap((v) => times.push(v))).subscribe();
  virtual.flush();
  show("virtual", [times.length, times.reduce((s, x) => (s * 31 + x) % 1000003, 7)]);
  show("chain", await Rx.lastValueFrom(Rx.range(0, 800).pipe(concatMap((x) => Promise.resolve(x)), observeOn(Rx.asapScheduler), scan((s, x) => s + x, 0))));
};
