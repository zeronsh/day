var seed=7;function R(n){seed=(Math.imul(seed,1103515245)+12345)&0x7fffffff;return (seed>>8)%n}
var C=[(a,b)=>a.k-b.k,(a,b)=>b.k-a.k,function(a,b){return a.k-b.k||b.i-a.i},(a,b)=>b.d-a.d||a.k-b.k||a.i-b.i,(a,b)=>a.d-b.d,(a,b)=>a.k<b.k?-1:a.k>b.k?1:0,(a,b)=>a.length-b.length,(a,b)=>a.g-b.g,(a,b)=>a.k-a.k,(a,b)=>a.a.k-b.a.k, (a,b)=>a.k-b.k||a.k-b.k||a.k-b.k||a.k-b.k||b.i-a.i];
var D=[1.5,-0,0,-1.5,Infinity,-Infinity,1e300,-1e-300,3,-7,2147483648,8,4,'5',null];
function h(s){var x=0;for(var i=0;i<s.length;i++)x=(x*31+s.charCodeAt(i))%1000000007;return x}
var gets=0;
for(var t=0;t<900;t++){var n=[2,3,7,8,9,20,47,48,49,100,300,1500][R(12)];if(t%9)n=Math.min(n,100);var wild=R(6),a=[];
for(var i=0;i<n;i++){var k=R(2)?R(10):R(100000)-50000,d=D[R(wild?11:15)],o;
switch(R(wild==1?6:3)){case 0:o={k:k,i:i,d:d,g:k};break;case 1:o={i:i,d:d,k:k,g:2};break;case 2:o={x:1,k:k,d:d,i:i,g:k};break;case 3:o={__proto__:{k:k}};o.i=i;o.d=d;break;case 4:o={get k(){gets++;return k},i:i,d:d};break;case 5:o=[i,k];o.k=k;o.i=i;o.d=d;o.g=0}
if(R(3)==0&&wild>3){o=[i,k,d];o.k=k;o.i=i;o.d=d} o.a=o; a.push(o)}
if(wild==2)a[R(n)]=undefined;
var c=C[R(C.length)],r;try{r=(R(2)?a.sort(c):a.toSorted(c)).map(function(o){return o?o.i:'u'}).join()}catch(e){r=e.message}
console.log(t,n,h(r),r.length,gets>0)}
var w=[];for(var i=0;i<300;i++)w.push([i,R(20),R(90)/4]);console.log(h(w.sort((a,b)=>b[1]-a[1]||a[0]-b[0]).join()),h(w.sort((a,b)=>a[2]-b[2]).join()));
var q=[{v:3,n:'a'},{v:1,n:'b'},{v:2,n:'c'},{v:1,n:'d'},{v:0,n:'e'},{v:9,n:'f'},{v:9,n:'g'},{v:-1,n:'h'},{v:5,n:'i'}];console.log(q.sort(function(a,b){return a.v-b.v}).map(o=>o.n).join(''),q.sort(function(a,b){return b.v-a.v}).map(o=>o.n).join(''));
