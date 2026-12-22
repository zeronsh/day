const show = (label, v) => console.log(label, JSON.stringify(v));
const attempt = (label, f) => { try { show(label, f()); } catch (e) { show(label, "threw " + e.name); } };
function mapped(a, b) { arguments[0] = "changed"; b = "b2"; return [a, arguments[1], arguments.length, Object.keys(arguments)]; }
show("mapped", mapped(1, 2, 3));
show("mapped short", mapped(1));
function strict(a) { "use strict"; arguments[0] = 9; a = 7; return [a, arguments[0], arguments.length]; }
show("strict", strict(1, 2));
function defaults(a, b = 2) { arguments[0] = 9; return [a, b, arguments.length, arguments[1] === undefined]; }
show("defaults", defaults(1));
function remap(a) { delete arguments[0]; arguments[0] = "new"; return [a, arguments[0]]; }
show("delete unmaps", remap(1));
function redefine(a) { Object.defineProperty(arguments, "0", { value: 5, writable: false }); a = 6; return [a, arguments[0]]; }
show("redefine unmaps", redefine(1));
function freeze(a) { Object.freeze(arguments); a = 2; return [a, arguments[0]]; }
show("freeze", freeze(1));
function closure(a) { const f = () => a; arguments[0] = "seen"; return f(); }
show("closure", closure(1));
function shape() { return [Object.prototype.toString.call(arguments), Object.getOwnPropertyNames(arguments), arguments.callee === shape, typeof arguments[Symbol.iterator]]; }
show("shape", shape(1, 2));
attempt("strict callee", () => (function () { "use strict"; return arguments.callee; })());
function rest(a, ...r) { return [a, r, r.length, Array.isArray(r)]; }
show("rest", [rest(), rest(1), rest(1, 2, 3)]);
show("rest length", rest.length);
function restAndArgs(a, ...r) { r[0] = "x"; return [arguments[1], arguments.length, r]; }
show("rest and arguments", restAndArgs(1, 2, 3));
function restDestructured(...[x, y = 5]) { return [x, y]; }
show("rest destructured", [restDestructured(1), restDestructured(1, 2, 3)]);
function spreadOn() { return Math.max(...arguments) + Math.max.apply(null, arguments); }
show("spread", spreadOn(4, 9, 2));
const arrow = function () { return (() => [arguments.length, arguments[0]])(); };
show("arrow", arrow("outer", 1));
function shadow(arguments) { return arguments; }
show("shadow", shadow(3));
function varShadow() { var arguments; return typeof arguments; }
show("var shadow", varShadow());
function duplicate(a, a) { return [a, arguments[0], arguments[1]]; }
show("duplicate", duplicate(1, 2));
function many() { let s = 0; for (let i = 0; i < arguments.length; i++) s += arguments[i]; return s; }
show("many", many(...Array.from({ length: 500 }, (_, i) => i)));
function length(a) { arguments.length = 1; return [...arguments]; }
show("own length", length(1, 2, 3));
