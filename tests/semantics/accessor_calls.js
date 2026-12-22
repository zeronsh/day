function eq(a,b,m){ if(!Object.is(a,b)) throw new Error("FAIL "+m+": "+String(a)+" != "+String(b)); }
class P { constructor(v){this._v=v;} get v(){return this._v;} set v(x){this._v=x;} get self(){return this;} get boom(){ throw new TypeError("b"+this._v);} set boom(x){ throw new RangeError("s"+x);} }
class Q extends P { get v(){ return super.v+1; } set v(x){ super.v=x*2; } }
let p=new P(3), s=0;
for(let i=0;i<1000;i++){ p.v=i; s+=p.v; eq(p.self,p,"self"); }
eq(s,499500,"sum");
let q=new Q(1); s=0; for(let i=0;i<100;i++){ q.v=i; s+=q.v; } eq(s,9900+100,"super");
for(let i=0;i<50;i++){ try{ p._v=i; p.boom; eq(1,2,"no"); }catch(e){ eq(e.message,"b"+i,"msg"); eq(e instanceof TypeError,true,"te"); if(i==40 && !/boom/.test(e.stack)) throw new Error("stack: "+e.stack); }
 try{ p.boom=i; eq(1,2,"no"); }catch(e){ eq(e.message,"s"+i,"msg"); } }
let o={get a(){return 1}, b:2}; function ga(o){return o.a}
for(let i=0;i<10;i++) eq(ga(o),1,"oa");
Object.defineProperty(o,"a",{get(){return 7}}); eq(ga(o),7,"redefined");
Object.defineProperty(o,"a",{value:9}); eq(ga(o),9,"data");
let proto={get z(){return 1}}, c=Object.create(proto); function gz(o){return o.z}
for(let i=0;i<10;i++) eq(gz(c),1,"z"); Object.defineProperty(proto,"z",{get:undefined,configurable:true}); 
eq(gz(c),undefined,"undef getter");
Object.defineProperty(proto,"z",{get:function*(){yield 5},configurable:true}); for(let i=0;i<5;i++) eq(gz(c).next().value,5,"gen");
Object.defineProperty(proto,"z",{get:async function(){return 5},configurable:true}); for(let i=0;i<5;i++) eq(gz(c) instanceof Promise,true,"async");
Object.defineProperty(proto,"z",{get:function(){return arguments.length},configurable:true}); for(let i=0;i<5;i++) eq(gz(c),0,"args");
Object.defineProperty(proto,"z",{set:function(){this.n=arguments.length},configurable:true}); for(let i=0;i<5;i++){ c.z=i; eq(c.n,1,"sargs");}
Object.defineProperty(proto,"z",{set:function(v){"use strict"; return 99},configurable:true}); for(let i=0;i<5;i++){ let r=(c.z=i); eq(r,i,"assign value");}
let ro={get x(){return 1}}; (function(){ "use strict"; for(let i=0;i<5;i++){ let t=0; try{ ro.x=1 }catch(e){ t=e instanceof TypeError } eq(t,true,"ro"); } })();
let sl={}; Object.defineProperty(sl,"t",{get:function(){return typeof this}}); for(let i=0;i<4;i++) eq(sl.t,"object","this");
let m=new Map([[1,2]]); for(let i=0;i<5;i++) eq(m.size,1,"size");
let depth=0; let rec={get r(){ depth++; return this.r; }}; let ok=false; try{ rec.r }catch(e){ ok=e instanceof RangeError } eq(ok,true,"recursion"); 
let big={get r(){ let a=[]; for(let i=0;i<50;i++) a.push({i}); return a.length; }}; s=0; for(let i=0;i<20000;i++) s+=big.r; eq(s,1000000,"gc");
let nest={get a(){return this.b+1}, get b(){return this.c+1}, get c(){return [1,2,3].map(x=>x+p.v).length}}; for(let i=0;i<50;i++) eq(nest.a,5,"nest");
console.log("accessors ok", depth > 1000);
