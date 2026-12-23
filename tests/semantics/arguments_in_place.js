const out=[];const log=(...a)=>out.push(a.map(x=>typeof x==='object'&&x?JSON.stringify(x):String(x)).join(' '));
function mk(n){const p=Array.from({length:n},(_,i)=>'p'+i).join(',');return Function(`return function(g){return function(${p}){ return g.apply(this, arguments); }}`)()}
function show(){return [this===globalThis?'G':typeof this, arguments.length, ...arguments]}
function showStrict(){'use strict';return [typeof this, arguments.length, ...arguments]}
function many(a,b,c,d,e,f,g){return [a,b,c,d,e,f,g]}
const arrow=(a,b)=>[a,b];function*gen(a){yield a;yield arguments.length}async function as(a){return a}
class K{constructor(){}}
for(let n=0;n<4;n++)for(let c=0;c<12;c++){const a=Array.from({length:c},(_,i)=>i+0.5);
 for(const g of [show,showStrict,many,arrow,show.bind({q:1},9),Math.max,mk(1)(show),mk(0)(mk(2)(showStrict))]){const w=mk(n)(g);
  for(const t of [undefined,null,5,'s',{x:1}])log(n,c,w.apply(t,a));log(w(...a));log({w}.w(...a));
  if(c==0)log(w());if(c==1)log(w(1));if(c==5)log(w(1,2,3,4,5));if(c==6)log(w(1,2,3,4,5,6));if(c==7)log(w(1,2,3,4,5,6,7))}
 log([...mk(n)(gen)(...a)]);try{mk(n)(K)(...a)}catch(e){log(e.message)}try{mk(n)({apply(){return 'own'}})(1);}catch(e){log(e.message)}
 try{mk(n)({})(1)}catch(e){log(e.constructor.name)}try{mk(n)(null)(1)}catch(e){log(e.constructor.name)}
 log(mk(n)({apply(t,x){return [Object.prototype.toString.call(x),x.length,...x]}})(...a))}
function P(){this.init.apply(this,arguments)}P.prototype.init=function(a,b,c,d,e,f){this.v=[a,b,c,d,e,f,arguments.length]};
for(let i=0;i<300;i++){log(new P(1).v,new P(1,2,3,4).v,new P(1,2,3,4,5).v,new P(1,2,3,4,5,6,7).v)}
function thr(){throw new Error('x')}function T(){thr.apply(this,arguments)}
function rec(n){if(n===0)return arguments.length;return rec.apply(this,arguments.length>3?[n-1,1]:[n-1,1,2,3,4,5,6,7,8])}log(rec(5000,1,2));
let depth=0;function inf(){depth++;return inf.apply(this,arguments)}for(const a of [[],[1],[1,2,3,4],[1,2,3,4,5,6]]){depth=0;try{inf(...a)}catch(e){log(e.constructor.name,depth>1000)}}
function after(a,b){const x=a*2;const r=show.apply(this,arguments);let y=[x,b,r.length];try{thr.apply(null,arguments)}catch(e){y.push(e.message)}return y}
for(let c=0;c<9;c++)log(after(...Array(c).fill(3)));
function twice(){return [many.apply(1,arguments),many.apply(2,arguments),(()=>many.apply(3,arguments))()]}for(let c=0;c<9;c++)log(twice(...Array(c).keys()));
function dflt(a=arguments.length,...r){return show.apply(this,arguments)}log(dflt(),dflt(1,2,3,4,5,6,7));
let h = 0;
const text = out.join('\n');
for (let i = 0; i < text.length; i++) h = (h * 31 + text.charCodeAt(i)) | 0;
console.log(out.length, h);
for (let i = 0; i < out.length; i += 101) console.log(out[i]);
