class S extends Uint8Array{get length(){return super.length-1}}
function f(a){let n=0;for(var i=0;i<a.length;i++)n++;return n}
const s=new S(9);console.log(f(s),f(s),f(s));
