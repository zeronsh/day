const Rx = require("rxjs");
const { map, filter, scan, mergeMap, switchMap, concatMap, take, takeUntil, reduce, share, groupBy, toArray, retry, catchError, bufferCount, withLatestFrom, distinctUntilChanged, pairwise, debounceTime, delay, finalize, zipWith, expand, materialize } = Rx;

module.exports = async function () {
  const seen = [];
  Rx.range(1, 40000).pipe(filter((x) => x % 3 === 0), map((x) => x * 2), scan((s, x) => (s + x) % 1000003, 0), bufferCount(1000), map((b) => b[b.length - 1])).subscribe((v) => seen.push(v));
  show("pipeline", seen);
  Rx.range(0, 3000).pipe(groupBy((x) => x % 5), mergeMap((g) => g.pipe(reduce((s, x) => s + x, 0), map((s) => [g.key, s]))), toArray()).subscribe((v) => show("groups", v));
  const subject = new Rx.Subject(), behaviour = new Rx.BehaviorSubject("b0"), log = [];
  const shared = subject.pipe(share());
  const sub = shared.pipe(withLatestFrom(behaviour), distinctUntilChanged((a, b) => a[0] === b[0])).subscribe({ next: (v) => log.push(v), complete: () => log.push("done") });
  shared.pipe(pairwise(), take(2), finalize(() => log.push("fin"))).subscribe((v) => log.push(["pair", v]));
  for (const v of [1, 1, 2, 3, 3, 4]) { subject.next(v); if (v === 2) behaviour.next("b1"); }
  subject.complete();
  show("subjects", [log, sub.closed]);
  let tries = 0;
  Rx.defer(() => { tries++; return tries < 3 ? Rx.throwError(() => new Error("try " + tries)) : Rx.of("ok", tries); }).pipe(retry(3), toArray()).subscribe((v) => show("retry", v));
  Rx.concat(Rx.of(1), Rx.throwError(() => new TypeError("boom")), Rx.of(2)).pipe(catchError((e) => Rx.of(e.message)), materialize(), toArray()).subscribe((v) => show("caught", v));
  const virtual = new Rx.VirtualTimeScheduler(), times = [];
  Rx.interval(10, virtual).pipe(takeUntil(Rx.timer(105, virtual)), switchMap((i) => Rx.of(i).pipe(delay(i % 3 ? 5 : 15, virtual))), debounceTime(8, virtual)).subscribe((v) => times.push([v, virtual.now()]));
  virtual.flush();
  show("virtual", times);
  Rx.of(1).pipe(expand((x) => (x < 500 ? Rx.of(x * 2) : Rx.EMPTY)), toArray()).subscribe((v) => show("expand", v));
  Rx.combineLatest([Rx.of(1, 2), Rx.of("a", "b")]).pipe(zipWith(Rx.from("xyz")), toArray()).subscribe((v) => show("combine", v));
  show("async", await Rx.lastValueFrom(Rx.from([3, 1, 2]).pipe(concatMap(async (x) => { await null; return x * 10; }), toArray())));
  show("asap", await Rx.firstValueFrom(Rx.from(Promise.resolve(5)).pipe(map((x) => x + 1))));
  try { await Rx.firstValueFrom(Rx.EMPTY); } catch (e) { show("empty", [e.name, e.message, e instanceof Rx.EmptyError]); }
};
