const ks=[0,-0,NaN,1.5,-1.5,2147483648,-2147483648,-2147483649,4294967296,1e300,Infinity,-Infinity,5e-324,1766600000000,0.1+0.2,0.3,2147483647,3];
const out=[];
for(let round=0;round<3;round++){ const m=new Map,s=new Set; for(const k of ks){ m.set(k,ks.indexOf(k)); s.add(k); m.set(k*2/2,"again"); m.set(k*1.5/1.5,"b") }
 out.push(m.size,s.size,[...m.keys()].map(x=>Object.is(x,-0)?"-0":String(x)).join()); for(const k of ks) out.push(m.get(k),m.get(k*2/2),s.has(k*0.5*2),m.has(k+0.25)); let h=1.5; out.push(m.get(h+h),m.get(h*2),s.has(h+h),s.has(-h*0)); 
 for(const k of ks) out.push(m.delete(k),m.has(k),s.delete(k*4/4)); out.push(m.size,s.size) }
console.log(out.join(" "));
