const pad = " ".repeat(5000);
const source = `(function () {${pad}
  function shared() {
    var total = 0, fixed = 7, self = this;
    let block = 1;
    function add(n) { total += n; return function deeper() { total += fixed; return () => total + block; }; }
    function reads() { return function inner() { return typeof later + typeof add + typeof self + fixed; }; }
    function later() { return function () { return reads()(); }; }
    block = 2;
    return [add(1)()(), reads()(), later()(), total];
  }
  function cycle() {
    function a(n) { return n ? (function step() { return b(n - 1); })() : "a"; }
    function b(n) { return n ? (() => c(n - 1))() : "b"; }
    function c(n) { return n ? (function step() { return a(n - 1); })() : "c"; }
    return a(4) + b(4) + c(4) + a.name;
  }
  function owners(x) {
    const arrow = () => () => [this.tag, arguments.length, new.target === undefined, x];
    return arrow()();
  }
  function mapped(x) {
    function change() { x = 5; }
    const seen = () => arguments[0];
    change();
    return seen() + x;
  }
  function early() {
    const tried = [];
    function look() { return function deep() { return value; }; }
    try { look()(); } catch (e) { tried.push(e.name); }
    let value = 3;
    tried.push(look()());
    return tried;
  }
  function rounds() {
    const kept = [];
    for (let i = 0; i < 3; i++) { kept.push(function outer() { return function inner() { return i++; }; }); }
    return kept.map(f => f()() + f()());
  }
  function kinds() {
    class Base { hidden = 1; get twice() { return (() => () => this.hidden * 2)()(); } }
    class Below extends Base { #own = 4; read() { return [1].map(() => super.twice + this.#own)[0]; } }
    function* counting() { const most = 2; for (let i = 0; i < most; i++) yield (() => i + most)(); }
    return [new Below().read(), ...counting()];
  }
  function named() {
    const f = function again(n) { return n ? (() => again(n - 1))() : typeof again; };
    return f(3);
  }
  function hidden(outer) {
    function show() { return function () { var outer = "own"; return (() => outer)(); }; }
    return show()() + outer;
  }
  return { shared, cycle, owners, mapped, early, rounds, kinds, named, hidden };
})`;
let all;
for (let load = 0; load < 4; load++) all = (0, eval)(source)();
for (let round = 0; round < 2; round++) {
  console.log(JSON.stringify([
    all.shared(), all.cycle(), all.owners.call({ tag: "t" }, 1, 2), all.mapped(1), all.early(),
    all.rounds(), all.kinds(), all.named(), all.hidden("given"),
  ]));
}
const many = Array.from({ length: 3000 }, (_, i) => `#p${i} = ${i};`).join("");
console.log((0, eval)(`(class { ${many} sum() { return this.#p0 + this.#p1500 + this.#p2999; } })`).prototype.sum.length);
