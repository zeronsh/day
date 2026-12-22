"use strict";
class A { get y(){return 1} static get z(){return 1} }
const tries = {
 inst(){ new A().y = 2 }, obj(){ ({get y(){return 1}}).y = 2 }, sym(){ const s=Symbol("q"); ({get [s](){return 1}})[s] = 2 },
 idx(){ ({get 0(){return 1}})[0] = 2 }, frozen(){ Object.freeze({y:1}).y = 2 }, arr(){ Object.freeze([1])[0] = 2 },
 prim(){ "abc".length = 1 }, prim2(){ (5).x = 1 }, mapsize(){ new Map().size = 1 }, noext(){ Object.preventExtensions({}).x = 1 }, del(){ delete Object.freeze({y:1}).y }, inh(){ Object.create(Object.freeze({y:1})).y=2 },
 inhget(){ class B extends A{}; new B().y=3 }, refl(){ const p=new Proxy({get y(){return 1}},{}); p.y=2 }, defn(){ Object.defineProperty(Object.freeze({}),"x",{value:1}) }, redefn(){ Object.defineProperty(Object.freeze({x:1}),"x",{value:2}) }, sup(){ class C{get x(){return 1}} class D extends C{ m(){ super.x=1 }} new D().m() },
};
for (const k in tries) try { tries[k](); console.log(k,"none") } catch(e){ console.log(k, e.name+": "+e.message) }
const o = { f() { return this }, h: {}, a: {} }, a = [1];
let u;
const calls = [
  () => u(), () => o.x(), () => o.a.b(), () => o.a.b.c(), () => o.f().f(1, (2)).x(2), () => o
    .f ( 1 )
    .zip(2), () => o.f().h.x(), () => o.f()?.h?.x(1), () => `${o.k()}`, () => new o.h, () => new u(1),
  () => o.x(...a), () => new u(...a), () => o.f(a.map(x => (x)), 1).y(), () => o.x`a`, () => (0, o.x)(1), () => (0, u)(), () => "x" in 1, () => (o.x)(1), () => { eval("o.zz()") }, function () { this.q() }.bind(o),
];
for (const c of calls) try { c(); console.log("none") } catch (e) { console.log(e.name + ": " + e.message) }
