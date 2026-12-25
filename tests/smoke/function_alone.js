"use strict";
var f=new Function("a","b=1","return function(){return this===undefined?a+b:arguments.callee.name}"); console.log(f.name,f.length,f.toString(),f(2).call(undefined),f.prototype.constructor===f, new f(1) instanceof Function);
var g=new (Object.getPrototypeOf(function*(){}).constructor)("n","for(let i=0;i<n;i++) yield [i,()=>i]"); console.log([...g(3)].map(x=>x[1]()), g.toString());
var a=new (Object.getPrototypeOf(async function(){}).constructor)("x","await null; return [x,new.target,typeof this]"); a(5).then(x=>console.log(x,a.name,'prototype' in a));
globalThis.zz=1; const cc=8; console.log(new Function("return [zz,cc,typeof f, this===globalThis, typeof anonymous]")());
var big="var t={};"; for(var i=0;i<400;i++) big+="t.f"+i+"=function(x){return x+"+i+"};"; big+="let q=5;t.z=()=>q+++cc;return t";
var t=new Function(big)(); console.log(t.f7(1),t.f399(1),t.z(),t.z(), t.f3.toString(), new Function(big).toString().length);
try{new Function("return zq.x")()}catch(e){console.log(e.message, /anonymous/.test(e.stack))}
for (const [p,b] of [["a","}"],["a){","("],["","super()"],["a,a","'use strict'"],["","await 1"]]) try{console.log(new Function(p,b).toString())}catch(e){console.log(e.name)}
var same=[1,2,3].map(()=>new Function("return function(){}")); console.log(same[0]!==same[1], same[0]()!==same[0]());
class A{}; class B extends Function{}; var bb=new B("return 1+this.length"); console.log(bb(), bb instanceof B, bb.call(bb));
