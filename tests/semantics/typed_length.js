var lines=[];function say(...a){lines.push(a.join(" "))}
function f(a){var s=0;for(var i=0;i<a.length;i++)s+=a[i];return s}
var u=new Uint8Array([1,2,3]);
for(var k=0;k<50;k++)f(u);
say(f(u),f([1,2,3,4]),f(new Float64Array(5).fill(2)),f(u),f({length:2,0:5,1:6}),f("ab"));
var L=Object.getPrototypeOf(Uint8Array.prototype);
var old=Object.getOwnPropertyDescriptor(L,'length');
function g(a){return a.length}
for(var k=0;k<50;k++)g(u);
say(g(u));
Object.defineProperty(L,'length',{get(){return 2},configurable:true});
say(g(u),f(u));
Object.defineProperty(L,'length',old);
say(g(u),f(u));
Object.defineProperty(Uint8Array.prototype,'length',{value:1,configurable:true});
say(g(u),f(u));delete Uint8Array.prototype.length;say(g(u),f(u));
var b=new ArrayBuffer(8,{maxByteLength:16}),t=new Uint8Array(b);for(var k=0;k<5;k++)g(t);say(g(t));b.resize(16);say(g(t),f(t));b.resize(3);say(g(t));
var d=new Uint8Array(9);for(k=0;k<9;k++)g(d);say(g(d));d.buffer.transfer();say(g(d),f(d));
var o=Object.create(u);try{say(g(o))}catch(e){say(e.name)}
u.x=1;say(g(u));Object.defineProperty(u,'length',{value:77});say(g(u));
class S extends Uint8Array{get length(){return super.length+1}};var s=new S(3);say(g(s),g(s),g(s),f(s));
var ob=Object.create(Uint8Array.prototype);try{g(ob)}catch(e){say(e.name)};try{g(ob)}catch(e){say(e.name)}
console.log(lines.join("\n"));
