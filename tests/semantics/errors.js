const line = e => e.stack.split("\n").slice(1).map(s => s.replace(/\(?[^\s(]*\/([^/]+:\d+):\d+\)?$/, "$1").trim());
function thrower() {
	null.x;
}
function middle() { thrower(); }
const messages = [
	() => null.x, () => undefined.x.y, () => (void 0)(), () => ({}).f(), () => { let q = 1; q(); }, () => new (() => 1),
	() => missing, () => { const c = 1; c = 2; }, () => { t; let t; }, () => { "use strict"; Object.freeze([1]).push(2); },
	() => [].reduce((a, b) => a), () => new Array(-1), () => "x".repeat(-1), () => (1).toFixed(200), () => Symbol() + "",
	() => 1n + 1, () => BigInt(1.5), () => ({}) instanceof 1, () => "a" in 1, () => JSON.parse("{"), () => { throw new EvalError("e"); },
	() => { for (const x of 5); }, () => { const [a] = {}; }, () => new Proxy({}, null), () => Reflect.construct(1), () => decodeURIComponent("%"),
];
for (const f of messages) { try { f(); console.log("no error"); } catch (e) { console.log(e.name, typeof e.message === "string" && e.message.length > 0, e instanceof Error, e.constructor === globalThis[e.name]); } }
try { middle(); } catch (e) { console.log(line(e).slice(0, 2).join(" / ")); }
function deep() { return deep() + 1; }
try { deep(); } catch (e) { console.log(e.name); }
const o = {};
Error.captureStackTrace(o);
console.log(typeof o.stack, Object.keys(o).length);
const cause = new Error("outer", { cause: "inner" });
console.log(cause.cause, Object.getOwnPropertyDescriptor(cause, "cause").enumerable, "cause" in new Error("x"));
console.log(String(new TypeError("t")), new AggregateError([1], "agg").errors.length, Object.prototype.toString.call(new RangeError));
const order = [];
const f = () => { try { order.push("try"); return order.push("value"); } finally { order.push("finally"); } };
f();
const g = () => { for (const i of [1, 2]) { try { continue; } finally { order.push(i); } } };
g();
const h = () => { try { throw 1; } catch { order.push("catch"); return "c"; } finally { return "f"; } };
order.push(h());
const k = () => { l: try { return 1; } finally { break l; } return 2; };
order.push(k());
try { try { throw "a"; } finally { throw "b"; } } catch (e) { order.push(e); }
try { throw { toString() { return "obj"; } }; } catch ({ toString }) { order.push(typeof toString); }
console.log(order.join());
