const R = require("ramda");

module.exports = function () {
  const people = R.times((i) => ({ id: i, name: "n" + (i * 7919) % 997, age: (i * 31) % 80, team: "abcde"[i % 5], address: { city: "c" + i % 13, geo: [i, -i] } }), 3000);
  show("groups", R.pipe(R.filter(R.where({ age: R.both(R.gte(R.__, 20), R.lt(R.__, 60)) })), R.groupBy(R.prop("team")), R.map(R.pipe(R.map(R.prop("age")), R.converge(R.divide, [R.sum, R.length]), Math.round)))(people));
  show("sorted", R.sortWith([R.descend(R.prop("age")), R.ascend(R.prop("name"))], people).slice(0, 5));
  const city = R.lensPath(["address", "city"]);
  show("lens", [R.view(city, people[3]), R.over(city, R.toUpper, people[3]), R.set(R.lensIndex(1), "x", [1, 2, 3])]);
  show("transduce", R.transduce(R.compose(R.map(R.multiply(3)), R.filter((n) => n % 2), R.take(200)), R.add, 0, R.range(0, 5000)));
  show("into", R.into({}, R.compose(R.map((p) => [p.name, p.id]), R.dropWhile(([, i]) => i < 5), R.take(4)), people));
  const f = R.curry((a, b, c, d) => [a, b, c, d].join());
  show("curry", [f(1)(2)(3)(4), f(R.__, 2, R.__, 4)(1)(3), f(1, R.__)(2, 3)(4), f.length, R.flip(f)(1, 2)(3, 4)]);
  show("equals", [R.equals({ a: [1, { b: new Date(3) }] }, { a: [1, { b: new Date(3) }] }), R.equals(new Map([[1, [2]]]), new Map([[1, [2]]])), R.equals(NaN, NaN), R.equals(0, -0), R.equals(/a/g, /a/i)]);
  show("text", R.toString([1, "a\"b", { x: [undefined, null, new Date(0)], y: /z/ }, new Set([1]), -0]));
  show("merge", R.mergeDeepWith(R.concat, { a: { v: [1] }, b: 2 }, { a: { v: [3], w: 4 } }));
  show("sets", [R.union([1, 2, NaN], [NaN, 3]), R.differenceWith(R.eqBy(R.prop("a")), [{ a: 1 }, { a: 2 }], [{ a: 1 }]), R.symmetricDifference([1, 2], [2, 3]), R.uniqBy(Math.abs, [-1, 1, 2]), R.countBy(Math.floor, [1.1, 1.9, 2])]);
  show("shape", [R.transpose([[1, 2, 3], [4], [5, 6]]), R.zipObj(["a", "b"], [1, 2]), R.splitWhenever(R.equals(2), [1, 2, 3, 2, 4]), R.aperture(2, R.range(0, 4)), R.partition(R.lt(2), [1, 2, 3, 4]), R.unnest([[1], [[2]]])]);
  show("evolve", R.evolve({ a: R.inc, b: { c: R.negate } }, { a: 1, b: { c: 2, d: 3 }, e: 4 }));
  show("cond", R.range(0, 6).map(R.cond([[R.equals(0), R.always("zero")], [(n) => n % 2, (n) => "odd" + n], [R.T, R.identity]])));
  show("reduceBy", R.reduceBy((s, p) => s + p.age, 0, (p) => p.address.city, people));
  const memo = R.memoizeWith(String, (n) => (n < 2 ? n : memo(n - 1) + memo(n - 2)));
  show("memo", memo(80));
};
