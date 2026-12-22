function where() { const o = {}; Error.captureStackTrace(o); return o.stack }
const show = (s) => s.map((c) => [c.getFunctionName(), c.getLineNumber(), c.getColumnNumber(), typeof c.getFileName(), c.isNative(), String(c).replace(/\(.*\//, "(")].join(" ")).join("\n");
console.log(Error.stackTraceLimit, JSON.stringify(Object.getOwnPropertyDescriptor(Error, "stackTraceLimit")));
console.log(typeof where());
Error.prepareStackTrace = (e, s) => s;
function outer() { return where() }
console.log(show(outer().slice(0, 2)));
const err = new TypeError("boom");
console.log(Array.isArray(err.stack), err.stack === err.stack, err.stack.length > 0);
function skipped() { const o = {}; Error.captureStackTrace(o, skipped); return o.stack }
function caller() { return skipped() }
console.log(caller()[0].getFunctionName());
Error.prepareStackTrace = function (e, s) { return this === Error && e.message + ":" + s.length };
Error.stackTraceLimit = 1;
console.log(new Error("one").stack);
Error.stackTraceLimit = 0;
console.log(new Error("none").stack);
Error.prepareStackTrace = () => { throw new RangeError("inner") };
Error.stackTraceLimit = 50;
try { new Error("x").stack } catch (e) { Error.prepareStackTrace = undefined; console.log(e.name) }
function deep(n) { if (n) return deep(n - 1); return new Error("deep").stack.split("\n").length }
console.log(deep(30) > 30);
Error.stackTraceLimit = 5; console.log(deep(30));

Error.stackTraceLimit = 2;
{ const e = new Error("a"); e.stack = "own"; Error.captureStackTrace(e); console.log(e.stack.split("\n")[0]) }
{ const e = Object.freeze({}); try { Error.captureStackTrace(e) } catch (x) { console.log(x.name) } }
Error.prepareStackTrace = (e) => { const inner = new Error("in"); return typeof inner.stack };
console.log(new Error("nested").stack);
