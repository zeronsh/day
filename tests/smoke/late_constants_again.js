const half = 1 / [2][0];
const word = "te" + ["xt"][0];
const none = [][0];
const seen = [];
const later = () => {
  seen.push((function () { return half; /* a function that is called where it stands and still waits for its call */ })());
  seen.push((() => { return [half, word]; /* a function that is called where it stands and still waits for its call */ })().join());
  seen.push((function (a) { return a + (() => { return word + half; /* one more that waits inside the one that waits */ })(); })("in "));
  seen.push(typeof (function () { return none; /* a function that is called where it stands and still waits for its call */ })());
  seen.push([...(function* () { yield half; yield word; /* a function that is called where it stands and yields */ })()].join());
  seen.push(new (class { value = (() => { return half; /* a function that is called where it stands, in a field */ })(); })().value);
};
for (let i = 0; i < 40; i++) new Function("a", "return a + " + i + ";" + " ".repeat(i * 200))(i);
later();
print(seen.join(" | "));
