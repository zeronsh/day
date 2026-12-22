const _ = require("lodash");

module.exports = function () {
  let seed = 7;
  const next = (n) => (seed = (seed * 48271) % 2147483647) % n;
  const people = _.times(8000, (i) => ({ id: i, name: _.capitalize(_.repeat(String.fromCharCode(97 + next(26)), 1 + next(5))), age: next(80), tags: _.times(next(4), () => "t" + next(9)), address: { city: "c" + next(20), geo: [next(100), next(100)] } }));
  show("group", _.mapValues(_.groupBy(people, "address.city"), (g) => _.round(_.meanBy(g, "age"), 3)));
  show("order", _.map(_.take(_.orderBy(people, ["age", "name", "id"], ["desc", "asc", "asc"]), 40), "id"));
  show("chain", _(people).filter((p) => p.tags.length > 1).flatMap("tags").countBy().toPairs().sortBy(1, 0).value());
  const copy = _.cloneDeep(people);
  _.set(copy, "[17].address.geo[1]", -1);
  show("equal", [_.isEqual(people, copy), _.isEqual(_.omit(people[3], "id"), _.omit(copy[3], "id")), _.differenceWith(copy.slice(0, 400), people.slice(0, 400), _.isEqual).length]);
  show("merge", _.merge({}, people[1], { address: { geo: [undefined, 5], zip: null }, tags: ["x"] }, _.defaultsDeep({ a: { b: 1 } }, { a: { c: [1, 2] } })));
  show("sets", [_.intersection(_.range(0, 900, 3), _.range(0, 900, 5)).length, _.xor([1, 2, 3], [3, 4]), _.uniqBy(people, (p) => p.age % 10).map((p) => p.id), _.zipObjectDeep(["a.b[0].c", "a.b[1].d"], [1, 2])]);
  show("words", ["fooBar-baz qux", "XMLHttpRequest", "déjà vu ÉTÉ", "one2three"].map((s) => [_.camelCase(s), _.kebabCase(s), _.snakeCase(s), _.startCase(s), _.words(s), _.deburr(s), _.truncate(s, { length: 8 })]));
  show("template", _.template("<% _.each(items, function (i) { %><li class='<%= i.c %>'><%- i.t %></li><% }) %>")({ items: [{ c: "a", t: "<b>&" }, { c: "b", t: "\"q\"" }] }));
  const memo = _.memoize((n) => (n < 2 ? n : memo(n - 1) + memo(n - 2)));
  show("functions", [memo(70), _.curry((a, b, c) => a + b * c)(1)(2, 3), _.flow([_.add, (x) => x * x])(1, 2), _.partialRight(_.map, (x) => x + 1)([1, 2]), _.padStart("7", 4, "ab"), _.chunk(_.range(7), 3)]);
  show("types", [new Map([[1, { a: 1 }]]), new Set([1]), new Date(5), /x/gi, new Uint8Array([1, 2]), Object(1), Symbol.iterator, null, NaN].map((v) => [_.isPlainObject(v), _.isMap(v), _.isDate(v), _.isRegExp(v), _.isTypedArray(v), _.toString(_.cloneDeep(v)).replace(/ \(.*\)$/, ""), _.isEqual(v, _.clone(v)), _.size(v)]));
  let total = 0;
  for (let i = 0; i < 30; i++) total += _.sumBy(_.filter(people, { age: i }), "id") + _.reduce(people, (s, p) => s + p.age, 0);
  show("total", total);
  const debounced = [];
  _.forOwn(_.invertBy({ a: 1, b: 2, c: 1 }), (v, k) => debounced.push(k, v));
  show("invert", debounced);
  show("get", [_.get(people, "[5].address.geo[0]"), _.get(people, ["5", "nope", "x"], "dflt"), _.has(people[0], "address.city"), _.at(people[2], ["id", "address.geo[1]"]), _.sortedIndexBy([{ x: 4 }, { x: 5 }], { x: 5 }, "x")]);
};
