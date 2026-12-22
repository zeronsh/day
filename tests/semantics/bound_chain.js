const chain = (f, n) => {
  for (let i = 0; i < n; i++) f = f.bind({ i }, i);
  return f;
};
const collect = chain(function (...a) { return [this.i, a.length, a[0], a[1], a.at(-2), a.at(-1)].join(); }, 20000);
console.log(collect(-1), collect(), collect.call(null, 7, 8));
const Base = function (...a) { this.shape = [a.length, a[0], a.at(-1), new.target === Base].join(); };
const Made = chain(Base, 20000);
console.log(new Made("x").shape, new Made() instanceof Base);
class Other {}
console.log(Reflect.construct(Made, ["s"], Other) instanceof Other, Reflect.construct(Made, ["s"], Other).shape);
console.log(Reflect.construct(Made, ["r"], Array) instanceof Array, Reflect.construct(Base.bind(null, 1), [], Base).shape);
const twice = Base.bind(null, 1);
console.log(Reflect.construct(twice.bind(null, 2), [3], twice).shape);
console.log(chain(Math.max, 500)(1000), chain(new Proxy((...a) => a.length, {}), 300)());
let first = 0;
for (let i = 0; i < 300; i++) first += chain((a, b) => a * 10 + b, 3)(5);
console.log(first, chain(() => 1, 2).name, chain(() => 1, 2).length);
