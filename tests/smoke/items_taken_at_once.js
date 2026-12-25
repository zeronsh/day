let out=[];
function f(x){ let [a,b,c]=x; return [a,b,c]; }
out.push(f([1,2,3]),f([1]),f([]),f([1,,3]),f("ab"),f(new Set([4,5])),f([1,2,3,4]));
{ let a=[9,8]; let b; [a,b]=a; out.push([a,b]); }
{ let a=[9,,7]; let b; [a,b]=a; out.push([a,String(b)]); }
Array.prototype[1]="P"; out.push(f([1,,3]),f([1])); { let a=[9,,7]; let b; [a,b]=a; out.push([a,b]); } delete Array.prototype[1];
function g(x){ let [,a,,b]=x; return [a,b]; } out.push(g([1,2,3,4]),g([1,2]));
function h(x){ let a,b; [a,a,b]=x; return [a,b]; } out.push(h([1,2,3]));
let s=0; for (const [k,v] of new Map([[1,2],[3,4]])) s+=k*v; for (const [k,v] of Object.entries({x:1,y:2})) s+=k+v; out.push(s);
const ro=Object.freeze([1,2]); out.push(f(ro));
class A extends Array{}; out.push(f(A.from([1,2])));
const ip=Object.getPrototypeOf([][Symbol.iterator]()); let closed=0;
ip.return=function(){closed++; return {}}; out.push(f([1,2,3,4]),closed); f([1]); out.push(closed); delete ip.return; out.push(f([1,2]),closed);
const on=ip.next; ip.next=function(){ const r=on.call(this); if(!r.done) r.value*=10; return r }; out.push(f([1,2])); ip.next=on; out.push(f([1,2]));
function c(x){ let [a,b]=x; return ()=>a+b } out.push(c([1,2])());
function* ge(x){ const [a,b]=x; yield a; yield b; } out.push([...ge([5,6])]);
function big(x){ const [a0,a1,a2,a3,a4,a5,a6,a7,a8,a9]=x; return a0+a9+a5 } out.push(big([0,1,2,3,4,5,6,7,8,9]));
try{ f(null) }catch(e){ out.push(e.message) }
function lp(){ let r=[]; o: for (const x of [[1,2],[3,4]]) { try { for (const y of x) { const [p,q]=[y,y+1]; if (p==2) continue o; r.push(p,q) } } finally { const [z]=x; r.push(z) } } return r } out.push(lp());
const {values}=Array.prototype; const arr=[1,2]; arr[Symbol.iterator]=function*(){yield 7;yield 8}; out.push(f(arr));
console.log(JSON.stringify(out, (k, v) => v === undefined ? "undefined" : v));
