"use strict";
var log = [];
function put(...x) { log.push(x.map(v => typeof v === "function" ? "fn" : String(v)).join(" ")); }
class Base { get kind() { return "base" + this.n } static make() { return "made" } }
class Below extends Base {
    constructor(text) { const later = () => eval(text); let r; try { r = later() } catch (e) { r = e.name } put("before", r && typeof r); super(); this.n = 1; put("after", eval("th\u0069s.n"), eval("new.target === Below"), eval("(() => th\u0069s.kind)()")) }
    get kind() { return eval("super.kind + '!'") }
    ask(text) { return eval(text) }
    static make() { return eval("super.make() + this.name") }
    held = eval("this instanceof Below && new.target === undefined");
    #own = 5;
    reads(text) { return eval(text) }
}
for (const text of ["thi", "1", "super()", "this", "\\u0074his", "() => 3"]) { try { const b = new Below(text); put("made", text, b.held, b.kind) } catch (e) { put("threw", text, e.name) } }
const b = new Below("0");
put(b.ask("super.kind"), b.ask("this.n"), b.ask("arguments.length"), b.ask("arguments[0]"), b.ask("new.target"), b.ask("text"), b.ask("(() => super.kind + this.n)()"), b.ask("eval('this.n')"), b.ask("eval('arg' + 'uments.length')"));
put(Below.make(), b.reads("this.#own"), b.reads("#own in this"));
function plain(text) { return eval(text) }
function named(text) { return (function me(n) { return n ? eval(text) : 7 })(1) }
for (const text of ["this", "arguments.length", "new.target", "((a) => arguments.length)(1, 2, 3)", "(function () { return arguments.length })(1, 2)", "`${th\u0069s}`", "argument", "class A { x = this; static y = 2 }; A.y", "async () => { await this }", "typeof arguments", "typeof th", "arguments = 1", "eval('th' + 'is')"]) { try { put(text, plain.call("me", text, 1)) } catch (e) { put(text, e.name) } }
for (const text of ["me(0)", "typeof me", "n", "eval('m' + 'e')(0)"]) put(text, named(text));
put(new (function (text) { this.got = eval(text) })("typeof new.target").got);
const arrow = text => eval(text);
for (const text of ["typeof this", "typeof arguments", "new.target"]) { try { put(text, arrow(text)) } catch (e) { put(text, e.name) } }
console.log(log.join("\n"));
