const join = Array.prototype.join, p = typeof print === "function" ? print : console.log;
const like = (n) => { const o = {}; for (let i = 0; i < n; i++) o[i] = i % 3 ? i : i / 2; o.length = n; return o; };
for (const n of [1, 2, 3, 17, 64, 200]) p(n, join.call(like(n)), join.call(like(n), "--").length);
(function () { p(join.call(arguments, "-")); })(1, 2.5, "a", null, 1e21, -0, NaN);
p(join.call(Object.assign(like(9), { 4: undefined, 5: "text" }), ""));
p(join.call(new Float32Array([0.5, 2, NaN]), "+"), [0.5, , "a", -1.25].join("; "));
