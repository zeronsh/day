const show = (...xs) => print(xs.map(x => JSON.stringify(x)).join(" "));
const slice = Array.prototype.slice, has = Object.prototype.hasOwnProperty;
const attempt = f => { try { return f(); } catch (e) { return e.name; } };

function strict() { "use strict"; return [slice.call(arguments), slice.call(arguments, 1), slice.call(arguments, -2, -1), slice.call(arguments, 3, 1), Array.isArray(slice.call(arguments))]; }
show(strict(1, 2, 3, 4), strict());
function mapped(a, b) { a = "A"; return [slice.call(arguments), slice.call(arguments, 1), a, b]; }
show(mapped(1, 2, 3), mapped(1), mapped());
function longer() { "use strict"; arguments.length = 5; return slice.call(arguments); }
function shorter() { "use strict"; arguments.length = 1; return slice.call(arguments); }
function odd() { "use strict"; arguments.length = "2"; return slice.call(arguments); }
function negative() { "use strict"; arguments.length = -1; return slice.call(arguments); }
function without() { "use strict"; delete arguments.length; return slice.call(arguments); }
function redefined() { "use strict"; Object.defineProperty(arguments, "length", { get() { return 2; } }); return slice.call(arguments); }
show(longer(1, 2, 3), shorter(1, 2, 3), odd(1, 2, 3), negative(1, 2), without(1, 2), redefined(1, 2, 3));
function gap() { "use strict"; delete arguments[1]; const s = slice.call(arguments); return [1 in s, s.length]; }
show(gap(1, 2, 3));
function species() { "use strict"; arguments.constructor = { [Symbol.species]: function () { throw 1; } }; return slice.call(arguments, 1); }
show(species(1, 2));
Object.prototype[1] = "proto";
show(gap(1, 2, 3), strict(1)[0]);
delete Object.prototype[1];

const sum = function () { let s = "" + arguments.length; for (const x of arguments) s += ":" + x; return s; };
const native = Math.max, bound = sum.bind(null, "b");
function applied() { return [sum.apply(null, arguments), native.apply(null, arguments), bound.apply(null, arguments), Reflect.apply(sum, null, arguments), String.fromCharCode.apply(null, arguments)]; }
show(applied(65, 66, 67), applied());
function appliedMapped(a) { a = 70; return [sum.apply(null, arguments), native.apply(null, arguments)]; }
show(appliedMapped(1, 2), appliedMapped(1));
function appliedChanged() { arguments.length = 1; const x = native.apply(null, arguments); arguments.length = 4; return [x, String(native.apply(null, arguments))]; }
show(appliedChanged(1, 2, 3));
function appliedGap() { delete arguments[0]; return [sum.apply(null, arguments), String(native.apply(null, arguments))]; }
show(appliedGap(1, 2));
class P { constructor(...xs) { this.xs = xs; } }
function constructed() { return Reflect.construct(P, arguments).xs; }
show(constructed(1, [2], 3));
function kept() { const p = new Proxy(sum, { apply(t, self, list) { list.push("more"); return [Array.isArray(list), Reflect.apply(t, self, list)]; } }); return [p.apply(null, arguments), arguments.length]; }
show(kept(1, 2));

const o = { a: 1, get b() { return 2; }, 3: 4 }, sym = Symbol("s"); o[sym] = 1; o.gone = 1; delete o.gone;
show(has.call(o, "a"), has.call(o, "b"), has.call(o, "3"), has.call(o, 3), has.call(o, "c"), has.call(o, sym), has.call(o, "gone"), has.call(o, "toString"), Object.hasOwn(o, "a"), Object.hasOwn(o, "z"));
show(has.call([1], "length"), has.call([1], 0), has.call("ab", 1), has.call("ab", "length"), has.call(function f() {}, "name"), has.call(function () {}, "prototype"), has.call(() => 1, "prototype"), has.call(globalThis, "Array"), has.call(globalThis, "nothing"), attempt(() => has.call(null, "a")));
const dictionary = {}; for (let i = 0; i < 500; i++) dictionary["k" + i] = i; for (let i = 0; i < 500; i += 2) delete dictionary["k" + i];
let n = 0; for (let i = 0; i < 520; i++) if (has.call(dictionary, "k" + i)) n++;
show(n, has.call(new Proxy({}, { getOwnPropertyDescriptor: (t, k) => k === "p" ? { value: 1, configurable: true } : undefined }), "p"));
let total = 0;
function grow() { const xs = slice.call(arguments, 1); xs.push({}); return xs.length + Math.min.apply(Math, arguments); }
for (let i = 0; i < 3000; i++) total += grow(i, i + 1, "7");
show(total);
