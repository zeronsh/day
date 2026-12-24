const out = [];
const say = (...a) => out.push(a.map((x) => (x === undefined ? "undefined" : JSON.stringify(x))).join(" "));
const put = (a, i, v) => { a[i] = v; };
const push = (a, v) => a.push(v);
for (const n of [0, 1, 2, 3, 4, 7, 40]) {
  const a = [], b = [], c = Array.from({ length: n }, (_, i) => i);
  for (let i = 0; i < n; i++) { put(a, i, i); push(b, i); }
  put(c, n, "x");
  put(c, n + 1, "y");
  say(a.length, b.length, a.join() === b.join(), c.length, c.at(-1));
}
for (const make of [() => [1, 2], () => [1, 2, 3], () => []]) {
  const fixed = Object.defineProperty(make(), "length", { writable: false });
  put(fixed, fixed.length, 9);
  let how = "kept";
  try { push(fixed, 9); } catch (e) { how = e.name; }
  say(fixed, fixed.length, how);
  try { (() => { "use strict"; fixed[fixed.length] = 1; })(); } catch (e) { say(e.name); }
  for (const lock of [Object.freeze, Object.seal, Object.preventExtensions]) {
    const shut = lock(make());
    put(shut, shut.length, 9);
    try { push(shut, 9); how = "pushed"; } catch (e) { how = e.name; }
    say(shut, how);
  }
}
const heard = [];
Object.defineProperty(Array.prototype, 3, { set(v) { heard.push(v); }, get() { return "up"; }, configurable: true });
const above = [1, 2, 3];
put(above, 3, "set");
say(above.length, heard);
try { push(above, "pushed"); } catch (e) { say(e.name); }
say(above.length, heard);
delete Array.prototype[3];
const big = [];
put(big, 5000000, 1);
put(big, 5000001, 2);
say(push(big, 3), big[5000002]);
class List extends Array {}
const list = new List();
for (let i = 0; i < 9; i++) put(list, i, i);
say(push(list, 9), list instanceof List, list);
const named = [];
named.tag = "t";
for (let i = 0; i < 20; i++) { put(named, named.length, { i }); push(named, [i]); }
say(named.length, named.tag, named[38], named[39]);
console.log(out.join("\n"));
