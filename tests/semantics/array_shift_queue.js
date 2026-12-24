const out = [];
const say = (...a) => out.push(a.map((x) => (x === undefined ? "undefined" : JSON.stringify(x))).join(" "));
const take = (a) => a.shift();
const attempt = (a) => { try { return take(a); } catch (e) { return e.name; } };
const row = (n, f = (i) => i) => { const a = []; for (let i = 0; i < n; i++) a.push(f(i)); return a; };
const queue = [];
let sum = 0;
for (let i = 0; i < 3000; i++) {
  queue.push({ i }, i + 0.5);
  if (i > 40) { sum += take(queue).i; sum += take(queue); }
}
say(sum, queue.length, queue[0], queue.at(-1));
while (queue.length) sum += queue.length % 2 ? take(queue) : take(queue).i;
say(sum, take(queue), queue.length);
const mixed = row(60);
for (let i = 0; i < 50; i++) { take(mixed); if (i % 3 === 0) mixed.unshift("u" + i); if (i % 7 === 0) mixed.push("p" + i); if (i % 11 === 0) mixed.splice(4, 2); }
say(mixed);
for (const n of [14, 15, 16, 17, 18, 40]) {
  const a = row(n);
  const got = [take(a), take(a), take(a)];
  a[a.length] = "end";
  a.length -= 1;
  a.sort((x, y) => y - x);
  say(got, a.length, a[0], a.at(-1), a.concat([1]).length, a.slice(2, 4));
}
const holes = row(30);
delete holes[0];
delete holes[2];
say(take(holes), take(holes), take(holes), 0 in holes, holes.length);
let heard = 0;
Object.defineProperty(Array.prototype, 0, { get() { return "up"; }, set(v) { heard++; }, configurable: true });
const above = row(30, String).map((x) => x);
delete above[0];
say(attempt(above), above.length, attempt(above), heard);
delete Array.prototype[0];
for (const lock of [Object.freeze, Object.seal, Object.preventExtensions, (a) => Object.defineProperty(a, "length", { writable: false })]) {
  const shut = lock(row(20));
  say(attempt(shut), shut.length, shut[0], shut[19]);
}
class List extends Array {}
const list = new List();
for (let i = 0; i < 30; i++) list.push(i);
say(take(list), take(list), list.length, list instanceof List);
const named = row(30);
named.tag = "t";
say(take(named), take(named), named.length, named.tag);
say(take.call(null, { length: 2, 0: "a", 1: "b", shift: [].shift }));
const own = row(20);
own.shift = () => "own";
say(take(own), own.length);
const copy = row(40);
let seen = 0;
copy.forEach((x) => { seen += x; take(copy); });
say(seen, copy.length);
const kept = [];
for (let i = 0; i < 200; i++) { const a = row(20, (j) => [i, j]); take(a); take(a); kept.push(a); }
say(kept.every((a, i) => a.length === 18 && a[0][0] === i && a[0][1] === 2 && a[17][1] === 19));
console.log(out.join("\n"));
