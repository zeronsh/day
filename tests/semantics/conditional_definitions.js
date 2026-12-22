function dirty() {
  var a = [1.5, 2.5], b = {}, c = "stale", d = 4, e = 5, g = 6, h = 7;
  return [a, b, c, d, e, g, h].length;
}
function show(name, f, ...args) {
  dirty();
  let result;
  try { result = f(...args); } catch (e) { result = e.name; }
  if (typeof result === "function") { dirty(); result = result(); }
  console.log(name, JSON.stringify(result), typeof result);
}
show("chain index", function (o) { o?.[x = 1]; var x; return x; }, null);
show("chain call", function (o) { o?.m(x = 1, y = 2); var x, y; return [x, y]; }, null);
show("chain member call", function (o) { o?.a.b(x = 1); var x; return x; }, null);
show("chain let", function (o) { let q; o?.[q = 1]; return q; }, null);
show("chain capture", function (o) { o?.[x = 1]; var x; return () => x; }, null);
show("chain base", function (o) { (x = o)?.[1]; var x; return x; }, null);
show("chain taken", function (o) { o?.[x = "a"]; var x; return x; }, {});
class A {}
show("chain super", () => new (class extends A { constructor(o) { o?.[super()]; return; } })(null));
show("chain super this", () => new (class extends A { constructor(o) { o?.[super()]; this.x = 1; } })(null));
show("chain super taken", () => new (class extends A { constructor(o) { o?.[super()]; this.x = 1; } })({}).x);
show("with delete", function (o) { with (o) { value = 1; delete o.value; return value; } var value; }, { value: 5 });
show("with closure", function (o) { with (o) { value = 1; } return () => value; var value; }, { value: 5 });
show("with missing", function (o) { with (o) { value = 1; } return value; var value; }, {});
const big = [];
for (let i = 0; i < 20000; i++) big.push({ i });
function count() { return arguments.length; }
class Base { constructor() { count(...big); } }
class Derived extends Base { m = () => eval("typeof this"); }
const kept = [];
for (let i = 0; i < 10; i++) {
  kept.push(Reflect.construct(Derived, []));
  const garbage = [];
  for (let j = 0; j < 20000; j++) garbage.push({ j, k: [j] });
}
console.log(kept.map(k => k.m()).join());
