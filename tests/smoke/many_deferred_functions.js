const n=2000;
let d="(function(){function m(){}var t={b:1};";for(let i=0;i<n;i++)d+="function f"+i+"(a){if(a.q){m(a.x,{p:a.y,q:[1,2,3]},function(z){return z.w+a})}return a}";
d+="var w=[";for(let i=0;i<n;i++)d+="f"+i+",";d+="];for(var i=0;i<"+n+";i++)w[i](t)})()";
for(let i=0;i<60;i++)Function(d)();
console.log("done");
