const L=[];const o={valueOf(){L.push('v');return 5},toString(){L.push('s');return 'S'}};const f=x=>{L.push('f'+x);return x};
const d=new Date(0);
console.log('a'+o+'b'+f(1)+'c'+o, L.join());
let s='';for(let i=0;i<300;i++)s=s+','+i;console.log(s.length,s.slice(-10));
s='';for(let i=0;i<300;i++)s=s+i+','+i+1.5;console.log(s.length);
console.log(1+2+'x'+3+4,1+'x'+2, null+'a'+undefined+true, 'a'+1n+'b', ('a'+1)+(2+'b')+'c', 'x'+[1,2]+'y'+{}+'z');
for(const q of [()=>'a'+Symbol()+'b',()=>1n+1+'a'+f(9),()=>'a'+f(1)+Symbol()+f(2)]){try{console.log(q())}catch(e){console.log(e.message)}}
console.log(L.join(),('a'+d+'b')===('a'+d.toString()+'b'),'π'+1+'é'+2.5+'z','a'+-0+'b','a'+1e21+'b'+NaN);
console.log('0'+1+2+3+4+5+6+7+8+9+10+11+12+13+14+15+16+17+18+19+20+'e'+o+'g');
{let z='q';z='<'+z+'>'+z;console.log(z);z=z+z+'!'+z;console.log(z)}
const u=Object.create({[Symbol.toPrimitive](h){return h}});console.log('a'+u+'b',u+'c'+u,`${u}`+'d'+u);
console.log('a'+(()=>{let t='k';return t+1+'-'+(t='m')+t})()+'b');
let big='x'.repeat(2000);let r='<'+big+'>'+big;console.log(r.length,r[2001],r[0]);
let h=5;console.log('a'+h+'b'+(h=6)+'c'+h, h+'a'+h++ +'b'+h);
