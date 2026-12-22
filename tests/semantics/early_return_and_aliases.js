class Base {}
const outcome = (C, ...args) => { try { new C(...args); return "made"; } catch (e) { return e.name; } };
print(outcome(class extends Base { constructor() { for (let i = 0; i < 5; i++) return undefined; super(); } }));
print(outcome(class extends Base { constructor(a) { if (a) return; super(); } }, 1), outcome(class extends Base { constructor(a) { if (a) return; super(); } }, 0));
print(outcome(class extends Base { constructor(a) { switch (a) { case 1: return; } super(); } }, 1));
print(outcome(class extends Base { constructor(a) { const f = () => super(); if (a) return; f(); } }, 1));
print(outcome(class extends Base { constructor() { try { return; } finally { super(); } } }));
print(outcome(class extends Base { constructor(a) { if (a) return {}; super(); } }, 1));

function named(x) { function x() {} arguments[0] = 42; return x; }
print(named(0));
function late(x) { let r = typeof arguments[0]; function x() {} return r; }
print(late(0), late());
function shared(x) { function x() { return 3; } return arguments[0](); }
print(shared(() => 4));
function assigned(x) { function x() {} x = 5; return arguments[0]; }
print(assigned(1), assigned());
function inArrow(x) { const f = () => typeof arguments[0]; function x() {} return f(); }
print(inArrow(1));
function twice(x, x) { function x() {} return typeof arguments[0] + typeof arguments[1]; }
print(twice(1, 2));

let closed = 0;
Object.prototype.return = function () { closed++; return {}; };
let a, b;
[a] = [1, 2]; print(closed);
[a, b] = [b, a]; print(closed);
let [c, d, e] = [1, 2]; print(closed);
delete Object.prototype.return;
[a, b] = [b, a]; print(closed);

const wide = (n) => Function(Array.from({ length: n }, (_, i) => "a" + i).join(), `return a${n - 1}`);
print(wide(60000)(1), wide(300)(...Array(300).fill(7)));
try { wide(66000); } catch (e) { print(e.name); }
