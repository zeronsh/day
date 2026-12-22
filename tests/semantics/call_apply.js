function eq(a,b,m){ if(!Object.is(a,b)) throw new Error("FAIL "+m+": "+String(a)+" != "+String(b)); }
function add(a,b,c){ return (this.z||0)+a+b+(c===undefined?100:c); }
function sloppy(){ return typeof this; } function strict(){ "use strict"; return this; }
function argc(){ return arguments.length; } function rest(...x){ return x.length; }
function fwd(){ return add.apply(this, arguments); }
function fwds(){ "use strict"; return add.apply(this, arguments); }
function fwdm(a){ a=5; return add.apply(this, arguments); }
function fwdl(){ arguments.length=2; return add.apply(this, arguments); }
function fwdd(a,b){ "use strict"; delete arguments[1]; return add.apply(this, arguments); }
function* gen(a){ yield a; yield this.z; }
class K { constructor(){ this.q=1 } }
const o={z:1000};
for(let i=0;i<300;i++){
 eq(add.call(o,1,2,3),1006,"call3"); eq(add.call(o,1,2),1103,"call2"); eq(argc.call(),0,"argc0"); eq(argc.call(null),0,"argc0"); eq(argc.call(null,1,2),2,"argc2");
 eq(rest.call(null,1,2,3),3,"rest"); eq(rest.apply(null,[1,2,3,4]),4,"rest"); eq(argc.apply(null,[1,,3]),3,"holes"); eq(argc.apply(null),0,"apply0"); eq(argc.apply(null,null),0,"apply null");
 eq(sloppy.call(1),"object","sloppy"); eq(strict.call(1),1,"strict"); eq(strict.call(),undefined,"strict");
 eq(fwd.call(o,1,2,3),1006,"fwd"); eq(fwds.call(o,1,2,3),1006,"fwds"); eq(fwdm.call(o,1,2,3),1010,"fwdm"); eq(fwdl.call(o,1,2,3),1103,"fwdl"); eq(fwdd.call(o,1,2,3),NaN,"fwdd");
 eq(add.apply(o,[1,2,3]),1006,"apply"); eq(add.apply(o,{length:2,0:1,1:2}),1103,"arraylike");
 eq([...gen.call(o,7)].join(),"7,1000","gen"); eq(Object.prototype.hasOwnProperty.call(o,"z"),true,"native"); eq(Math.max.apply(null,[1,5,2]),5,"native apply");
 eq(Array.prototype.slice.call([1,2,3],1).join(),"2,3","slice"); eq(add.call.call(add,o,1,2,3),1006,"callcall"); eq(add.apply.call(add,o,[1,2,3]),1006,"applycall"); eq(add.bind(o,1).call(null,2,3),1006,"bound");
 let t=0; try{ K.call({}) }catch(e){ t=e instanceof TypeError } eq(t,true,"class"); t=0; try{ add.call.call(5) }catch(e){ t=e instanceof TypeError } eq(t,true,"noncallable");
 t=0; try{ (function(){ throw i }).call(null) }catch(e){ t=e } eq(t,i,"throw"); t=0; try{ add.apply(null,5) }catch(e){ t=e instanceof TypeError } eq(t,true,"apply prim");
}
let ok=false; try{ (function f(){ f.call(null) })() }catch(e){ ok=e instanceof RangeError } eq(ok,true,"rec"); ok=false; try{ (function f(){ f.apply(null,arguments) })(1) }catch(e){ ok=e instanceof RangeError } eq(ok,true,"rec apply");
eq(argc.apply(null,new Array(5000).fill(0)),5000,"big"); 
console.log("call and apply ok");
