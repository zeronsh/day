(async function(){
 console.log((await Array.fromAsync([1,2,3])).join());
 console.log((await Array.fromAsync([Promise.resolve(1),2], async function(x,i){return x*10+i+this.z}, {z:5})).join());
 console.log((await Array.fromAsync({length:2,a:1}, function(x,i){return i})).join());
 var C=function(){}; C.fromAsync=Array.fromAsync; var c=await C.fromAsync([4,5]); console.log(c.length,c[0],c[1],Array.isArray(c));
 try { await Array.fromAsync(null) } catch(e) { console.log(e.message) }
 try { await Array.fromAsync([1], 5) } catch(e) { console.log(e.message) }
 async function* g(){ yield 1; yield 2 } console.log((await Array.fromAsync(g())).join());
 console.log(Array.fromAsync.name, Array.fromAsync.length);
})();
