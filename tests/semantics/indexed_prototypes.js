function eq(a,b){ if(a!==b) throw new Error(a+" != "+b); }
const a=[]; for(let i=0;i<100;i++) a.push(i); eq(a.length,100);
Object.prototype[3]="p"; const b=[1,2]; b[4]=1; eq(b[3],"p"); eq(2 in b,false); delete Object.prototype[3]; eq(b[3],undefined);
class V extends Array{}; V.prototype[1]="q"; const v=new V(); v.push(1); eq(v[1],"q"); v.push(2); eq(v[1],2); eq(v.length,2);
Object.defineProperty(Array.prototype,5,{set(x){this.hit=x},get(){return "g"},configurable:true}); const c=[0,1,2,3,4]; c[5]=9; eq(c.hit,9); eq(c.length,5); c.hit=0; c.push(7); eq(c.hit,7); eq(c.length,6);
const pr={}; const kid=Object.create(pr); pr[0]="z"; eq(kid[0],"z"); const n=[]; Object.setPrototypeOf(n,Object.assign(Object.create(Array.prototype),{7:"s"})); eq(n[7],"s");
console.log("indexed prototypes ok");
