function survives(label, f) {
  try { f(); } catch (e) { if (!(e instanceof RangeError)) throw e; }
  console.log(label, "survived");
}

const next = Object.getPrototypeOf(Iterator.from({ next() {} })).next;
let wrapped = { next() { return { value: 1, done: false }; } };
for (let i = 0; i < 300000; i++) {
  wrapped = Object.setPrototypeOf(Iterator.from(wrapped), null);
  wrapped.next = next;
}
const iterable = { [Symbol.iterator]() { return wrapped; } };
survives("wrapped for-of", () => { for (const x of iterable) break; });
survives("wrapped destructuring", () => { const [x] = iterable; });
survives("wrapped drop", () => { Iterator.prototype.drop.call(wrapped, 2).next(); });
survives("wrapped yield*", () => { (function* () { yield* iterable; })().next(); });

let bound = class {};
for (let i = 0; i < 300000; i++) {
  bound = Object.setPrototypeOf(Function.prototype.bind.call(bound, null), null);
  Object.defineProperty(bound, "name", { value: 0 });
}
survives("bound instanceof", () => ({}) instanceof bound);
