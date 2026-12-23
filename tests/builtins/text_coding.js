const P = console.log;
var x=12345;function rnd(n){x=(Math.imul(x,1103515245)+12345)&0x7fffffff;return (x>>8)%n}
function h(s){var x=5381;for(var i=0;i<s.length;i++)x=(x*33+s.charCodeAt(i))|0;return x}
var alph=["a","Z","0"," ","%","/","?","#","&","\u00e9","\u00ff","\u0080","\u0431","\u4e2d","\ud83d\ude00","-","_","~","'","(","+","@",";","\u007f","\u0000"];
var fr=["%","%4","%41","%zz","%u","%u0431","%u04","%D0%B1","%D0","%E4%B8%AD","%F0%9F%98%80","%ED%A0%80","%C0%80","%F5%80%80%80","%2F","%23","%2f","abc","abcdefghijklmnopqrstuvwxyz","\u0431","\u00e9","%e9","%F4%90%80%80","%E0%80%80","%25"];
var fs=[encodeURI,encodeURIComponent,escape],gs=[decodeURI,decodeURIComponent,unescape],acc=0,bad=0;
for(var t=0;t<20000;t++){var s="",n=rnd(t%7==0?90:12);var hi=rnd(3);for(var i=0;i<n;i++)s+=alph[rnd(hi==0?9:hi==1?12:alph.length)];
 for(var f of fs){var r;try{r=f(s)}catch(e){r=e.name}acc=(acc*31+h(r))|0}
 for(var k=0;k<3;k++){try{if(gs[k](fs[k](s))!==s)bad++}catch(e){}}
 s="";n=rnd(t%5==0?40:6);for(var i=0;i<n;i++)s+=fr[rnd(hi==0?fr.length:hi==1?8:14)];
 for(var f of gs){var r;try{r=f(s)}catch(e){r=e.name}acc=(acc*31+h(r))|0}}
P(acc,bad);
for(var i=0;i<40;i++)for(var j=0;j<20;j+=3){var s=" ".repeat(i)+"\t".repeat(j%4)+"x y"+"\u00a0".repeat(j%3)+" ".repeat(j);acc=(acc*31+h(s.trim())+h(s.trimStart())*3+h(s.trimEnd())*7)|0;s+="\u2003";s="\u0431".slice(1)+s;acc=(acc*31+h(s.trim())+h(s.trimStart())*3+h(s.trimEnd())*7)|0}
for(var i=0;i<100;i++)acc=(acc*31+h("a".repeat(i))+h("ab".repeat(i))+h("\u0431".repeat(i))+h("x".padStart(i,"0"))+h("x".padEnd(i))+h("x".anchor("a\"b".repeat(i))))|0;
P(acc);
var F=["NFC","NFD","NFKC","NFKD"], acc=[0,0,0,0];
var marks=["","\u0301","\u0308\u0301","\u0327","\u1161","\u11a8","\u0338","\u05b0","\u3099","\u09be","a","\u0430"];
for(var f=0;f<4;f++){for(var c=0;c<0x10000;c+=c>0x3400&&c<0xf900?29:1){if(c>=0xd7a4&&c<0xe000)continue;for(var m=0;m<marks.length;m++){var s="\u0431"+String.fromCharCode(c)+marks[m];var r=s.normalize(F[f]);acc[f]=(acc[f]*31+h(r))|0}}P(F[f],acc[f])}
var sorts=0;var pre=["","a","\u00e9","e\u0301","\u0439","\u0438\u0306","\u0438","\u1100\u1161","\uac00","\uac00\u11a8","\uac01","\u4e2d","\u0301","ab\u0431","ab\u0431\u0301","z","\u212b","\u00c5"],n=0,o=[];
for(var a of pre)for(var b of pre)for(var a2 of ["","x","\u0301","\u0431"])for(var b2 of ["","x","\u0301","\u11a8"]){for(var q of ["","\u0431".repeat(40),"k".repeat(70),"\u0438"]){var A=(q+a+a2),B=(q+b+b2),e=A.normalize(),d=B.normalize(),w=e<d?-1:e>d?1:0;if(e===d&&A.localeCompare(B)!==0)o.push(escape(A)+"|"+escape(B));sorts+=w;n++}}
P(n,sorts,o.length);if(o.length)P(o.slice(0,5).join("\n"));
