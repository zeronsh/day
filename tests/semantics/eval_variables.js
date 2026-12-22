let sets = 0;
({});
Object.defineProperty(Object.prototype, "x", { set() { sets++; }, configurable: true });
(function () { eval("var x = 42"); print(sets, x, eval("x")); })();
delete Object.prototype.x;
(function () { eval("var __proto__ = { q: 1 }"); print(typeof q, __proto__.q); })();
(function () { eval("var toString"); print(typeof toString); })();

var x = 1;
function reads(f = () => x) { eval("var x = 2"); return [f(), x]; }
print(reads());
function readsLater(f = () => eval("x")) { eval("var x = 2"); return [f(), x]; }
print(readsLater());
function writes(f = () => { x = 9; }) { eval("var x = 2"); f(); return x; }
print(writes(), x);
x = 1;
function both(a = eval("var x = 5"), f = () => x) { eval("var x = 6"); return [f(), x]; }
print(both());
function through(a = eval("var x = 5"), f = () => x) { eval("x = 6"); return [f(), x]; }
print(through());
function parameter(a = 1, f = () => a) { eval("var a = 6"); return [f(), a]; }
print(parameter());
function body(a = 1, f = () => a) { var a; eval("a = 7"); return [f(), a]; }
print(body());
function declared(a = 1, f = () => typeof b) { eval("function b() {}"); return [f(), typeof b]; }
print(declared());
function deleted(a = 1, f = () => typeof b) { eval("var b = 1"); return [f(), delete b, typeof b]; }
print(deleted());
function* suspended(a = 1, f = () => x) { eval("var x = 3"); yield x; yield f(); }
print([...suspended()]);
