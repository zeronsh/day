function src(body){ return "(" + body + ")" }
var big = '"' + "z".repeat(4200) + '"';
var cases = [
 `{"a":${big},"b":1}`, `{a:${big},b:'it\\'s "q"',c:!0,d:!1,e:.5,f:-.25,g:-0,}`, `[${big},[],{},[[]],null,true,false,1e3,-5,]`,
 `{"a":${big},"__proto__":{x:1}}`, `{a:${big},__proto__:{x:1}}`, `{a:${big},1:2,0:3,"5":6}`, `{a:${big},01:2}`, `{a:${big},b:0x10}`,
 `{a:${big},b:1_000}`, `[${big},,3]`, `[${big},[,]]`, `[${big},[1,]]`, `{a:${big},"é":"ü","日":"本\\u0041\\ud83d"}`, `{a:${big},"x":"\\x41\\v\\0"}`,
 `{a:${big},b:5.}`, `{a:${big},b:1n}`, `{a:${big},b:"\u2028"}`, `{a:${big}, /*c*/ b:2}`, `{a:${big},b:undefined}`, `{a:${big},a:2,a:3}`,
 `{a:${big},b(){return 1}}`, `{a:${big},get b(){return 1}}`, `{a:${big},if:1,true:2}`, `[${big}].length`, `[${big}]+1`, `[${big},'a\\\nb']`, `[${big},"\t"]`,
 `[${big},'\\"']`, `[${big},'"\\\\']`,`[${big},'\\n\\u00e9é']`,`[${big},-1.5e-7,123456789012345678901234567890]`, `[${big},.5e3]`,`[${big},-x]`,`[${big},1 2]`,`{a:${big} b:1}`,`[${big},"a]`,`[${big}}`,`{a:${big}]`,`[${big}`,`[${big},{a:{b:[1,2,{c:3}]}}]`,`[${big},+1]`,`[${big},{}]`,`{a:${big},b:{},c:[]}`,`{a:${big},"\\u0061":5}`, `{a:${big},$x_1:5,é:4}`,`{a:${big},1.5:5}`,`{a:${big},9007199254740993:5}`,`{a:${big},b}`,`[${big},...[1,2]]`,
];
for (var c of cases) { var r; try { r = eval(src(c)); r = typeof r === "object" ? JSON.stringify(r) + Object.keys(r).length + (Object.getPrototypeOf(r) === Object.prototype) + Object.is(r.g,-0) + (r.length||0): String(r) } catch (e) { r = e.name + " " + (e instanceof SyntaxError) } console.log(r.replace(/z+/,"Z")) }
for (var c of [`[${big}] = [1]`,`({a:${big}} = {})`,`([${big}]) => 1`,`for([${big}] of [1]);`,`[[${big}]] = [1]`,`var x=[${big}]\n;x.length`,`var x=[${big}]\nx.length`,`(function(){"use strict"; return [${big},{a:1}]})()[1].a`,`function f(){return [${"1,".repeat(40000)}2]} f().length`,`for(var i=0;i<3;i++) var q=[${big}]; q.length`,`var {a:[,z]}={a:[${big},7]};z`,`class A{x=[${big},3]}; new A().x[1]`, `[${big}] == 1`, `[${big},2][1]`]) { try { r=String(eval(c)) } catch(e) { r=e.name + " " + (e instanceof SyntaxError) } console.log(r.replace(/z+/,"Z")) }
