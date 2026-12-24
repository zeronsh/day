function chain(n) { var f = function (x) { return x; }; for (var i = 0; i < n; i++) f = wrap(f, i); return f; }
function wrap(g, k) { return function (x) { return g(x + k) | 0; }; }
var sum = 0; for (var i = 0; i < 40000; i++) sum = (sum + chain(20)(i)) | 0; print(sum);
