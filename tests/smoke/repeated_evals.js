var out=[];
function f(x){return eval('var q=x*2; (function(){return q+=1})')} var a=f(1),b=f(5);a();a();b();print(a(),b(),a===b);
var g=x=>x,t=[];function tag(s){t.push(s);return s} for(var i=0;i<3;i++)eval('tag`a${i}b`');print(t[0]!==t[1],t[1]!==t[2]);
for(var i=0;i<3;i++)out.push(new Function('a','b','return a+b'));print(out[0]!==out[1],out[1](2,3),out[2]+'');
var F=[];for(var i=0;i<4;i++)F.push((0,eval)('(class{#p=1;static is(o){return #p in o}})'));print(F[0].is(new F[1]),F[0].is(new F[0]));
for(var i=0;i<3;i++){try{new Function('a','b){','return 1')}catch(e){print(e.message)} try{new Function('/*','*/){return 9')}catch(e){print(e.name,e.message)}}
for(var i=0;i<3;i++){let k=i;print(eval('k'),eval('let k=9;k'),eval('/x/g').lastIndex)}
for(var i=0;i<2;i++)print(eval('"é"').length,eval('"Ã©"').length);
function s(o){with(o){return eval('v')}} print(s({v:1}),s({v:2}),s({v:3}));
function* G(n){yield eval('n');yield eval('n+1')} print([...G(1),...G(5)]+'');
function u(n){return n?eval('u(n-1)')+1:0} print(u(50));
for(var i=0;i<4;i++){try{eval('zz')}catch(e){print(e.message)} if(i==1)globalThis.zz=5;}
for(var i=0;i<3;i++){var r=eval('[1,{a:2}]');r[1].a++;r.push(1);print(JSON.stringify(r));}
for(var i=0;i<3;i++){var h=eval('(function h(){h.c=(h.c||0)+1;return h.c})');print(h())}
(function(){'use strict';for(var i=0;i<3;i++){try{print(eval('var w=1;w'),typeof w)}catch(e){print(e.message)}}})();
var churn=[];for(var i=0;i<300;i++){for(var j=0;j<200;j++)churn[j]={a:[i,j]};var v=eval('i%7+churn.length')+new Function('n','return n*2')(i);if(i%100==99)print(v)}
