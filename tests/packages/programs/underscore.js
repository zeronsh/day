const _ = require("underscore");

module.exports = function () {
  const rows = _.times(20000, (i) => ({ id: i, bucket: (i * 7919) % 13, score: (i * 104729) % 1009 }));
  for (let k = 0; k < 5; k++) {
    show("group", _.mapObject(_.groupBy(rows, "bucket"), (g) => _.max(g, (r) => r.score).id + _.reduce(g, (s, r) => s + r.score, 0)));
    show("sorted", _.chain(rows).sortBy("score").pluck("id").first(20).value());
  }
  show("index", _.keys(_.indexBy(rows, "score")).length);
  show("partition", _.map(_.partition(rows, (r) => r.score > 500), _.size));
  show("equal", [_.isEqual({ a: [1, { b: new Date(1) }] }, { a: [1, { b: new Date(1) }] }), _.isEqual([NaN, 0], [NaN, -0]), _.isEqual(new Set([1, [2]]), new Set([1, [2]]))]);
  show("template", _.template("hello: <%= name %> <% _.each(l, function(x) { %><%- x %>,<% }); %>")({ name: "<moe>", l: ["&", "'"] }));
  show("misc", [_.flatten([1, [2, [3, [4]]]]), _.object(["a", "b"], [1, 2]), _.escape("<&\">"), _.range(10, 0, -3), _.without([1, 2, 1], 1), _.zip([1, 2], [3, 4]), _.invert({ a: "b" }), _.compose((x) => x + 1, (x) => x * 2)(5), _.isArguments((function () { return arguments; })())]);
};
