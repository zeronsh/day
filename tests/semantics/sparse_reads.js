var t={};t[100]="a";t[7000]={x:1};t[50]=5;Object.defineProperty(t,60,{get(){return "g"}});
function f(i){return t[i]}
var out=[];for(var k=0;k<3;k++)out.push(f(100),f(50),f(60),f(7000).x,f(1),f(-1),f(8000));
Object.prototype[8000]="up";out.push(f(8000));delete Object.prototype[8000];
delete t[100];out.push(f(100));Object.prototype[100]="q";out.push(f(100));delete Object.prototype[100];
var a=[];a[4000000]=1;a[3]=2;function g(i){return a[i]};out.push(g(3),g(4000000),g(5),g(-1),g(4294967295));
var ar=(function(p,q){arguments[90000]=7;p=9;return [arguments[0],arguments[90000],arguments[1]]})(1,2);out.push(ar);
console.log(out.join());
