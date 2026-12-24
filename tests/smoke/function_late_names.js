function fn(){}; fn[4]=1; console.log(Object.keys(fn)); const l=[]; for (const k in fn) l.push(k); console.log(l, fn[4]);
function f2(){}; f2.x=1; console.log(Object.getOwnPropertyNames(f2)); for (const k in f2) console.log(k); 
const s = Object.create(fn); s.name2 = 1; Reflect.set({}, "k", 3, fn); function f3() {} f3[2] = 1; f3.length2 = 2; f3[1] = 0; console.log(Reflect.ownKeys(f3), Reflect.ownKeys(fn)); class K { static m() {} } K.z = 1; console.log(Reflect.ownKeys(K));
