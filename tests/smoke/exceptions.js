const out = []; const log = (...a) => out.push(a.map(String).join(" "));
const f = (x) => { try { if (x === 1) return "try"; if (x === 2) throw "t"; log("body"); } catch (e) { log("catch", e); return "catch"; } finally { log("finally", x); if (x === 4) return "override"; } return "end"; };
log(f(1)); log(f(2)); log(f(3)); log(f(4));
const nest = () => { try { try { throw 1; } finally { log("in"); } } catch (e) { try { throw e + 1; } catch (e) { return e; } finally { log("out"); } } }; log(nest());
for (const i of [1, 2, 3]) { try { if (i === 2) continue; if (i === 3) break; log("i", i); } finally { log("f", i); } }
const loop = () => { while (true) { try { return "r"; } finally { break; } } return "broke"; }; log(loop());
try { throw new Error("msg", { cause: "why" }); } catch ({ message, cause }) { log(message, cause); }
for (const E of [Error, TypeError, RangeError, SyntaxError, ReferenceError, EvalError, URIError]) { const e = new E("m"); log(e, e.name, e instanceof Error, Object.prototype.toString.call(e)); }
const ae = new AggregateError([1, 2], "agg"); log(ae.errors.length, ae.message); log(typeof new Error("x").stack);
try { [].reduce((a) => a); } catch (e) { log(e.name); } try { new Array(-1); } catch (e) { log(e.name); } try { "x".repeat(-1); } catch (e) { log(e.name); } try { (1).toFixed(101); } catch (e) { log(e.name); } try { JSON.parse("{"); } catch (e) { log(e.name); } try { new RegExp("("); } catch (e) { log(e.name); } try { eval("let 1"); } catch (e) { log(e.name); } try { decodeURIComponent("%"); } catch (e) { log(e.name); } try { Symbol() + ""; } catch (e) { log(e.name); } try { 1n + 1; } catch (e) { log(e.name); } try { null[Symbol.iterator]; } catch (e) { log(e.name); } try { ({}).x.y; } catch (e) { log(e.name); } try { let o = Object.freeze({ a: 1 }); (() => { "use strict"; o.a = 2; })(); } catch (e) { log(e.name); }
try { try { throw 1; } finally { throw 2; } } catch (e) { log(e); } const deep = (n) => { if (n === 0) throw new Error("deep"); try { deep(n - 1); } finally { cnt++; } }; let cnt = 0; try { deep(100); } catch (e) { log(e.message, cnt); }
console.log(out.join("\n"));
