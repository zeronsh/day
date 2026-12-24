function f(a){ a=[a]; a=[a,1]; a=[a,2,a]; a=[1,a,3,a]; a=[a,a,a,a,a]; a=[a,1,a,2,a,3,a]; return a}
console.log(JSON.stringify(f(7)));
var g=(a,b,c,d,e)=>{ b=[a,b]; c=[a,b,c]; d=[a,b,c,d]; e=[a,b,c,d,e]; return [e,d,c,b,a,e]}; console.log(JSON.stringify(g(1,2,3,4,5)));
