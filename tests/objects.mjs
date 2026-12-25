import { spawn } from "node:child_process";
import { mkdtempSync, writeFileSync } from "node:fs";
import { cpus, tmpdir } from "node:os";
import { join } from "node:path";
import { NODE_DECIDES, REFERENCE, seen } from "./reference.mjs";

const [day = "build/day-release", first = "1", last = "1000", ...flags] = process.argv.slice(2);
const TIMEOUT = 20000;
const WORKERS = Math.max(1, cpus().length - 2);
const SHOWN = 12;

const PRELUDE = `const sy=Symbol("sy"),s2=Symbol("s2");
const show=(v,d=0)=>{if(typeof v==="function")return "F";if(typeof v==="symbol")return String(v);if(typeof v==="string")return "'"+v+"'";if(v===null||typeof v!=="object")return Object.is===undefined?String(v):String(v);if(d>2)return "~";let r=Array.isArray(v)?"[":"{";for(const k of Object.getOwnPropertyNames(v)){const p=Object.getOwnPropertyDescriptor(v,k);r+=k+":"+("value" in p?show(p.value,d+1):"<"+(p.get?"g":"")+(p.set?"s":"")+">")+(p.writable?"w":"")+(p.enumerable?"e":"")+(p.configurable?"c":"")+","}for(const k of Object.getOwnPropertySymbols(v))r+=String(k)+":"+show(v[k],d+1)+",";return r+"}"};
let step=0;const T=(f)=>{step++;try{console.log(step,show(f()))}catch(e){console.log(step,e.name+": "+e.message)}};
class B{#p=1;static s=5;q=2;constructor(...a){this.n=a.length}m(x){return "Bm"+x+this.#p}get g(){return this.v}set g(v){this.v=v}static has(o){return #p in o}bump(){return this.#p++}static st(){return this.s}}
class C extends B{r=this.q;constructor(a,b){super(a,b,3);this.c=a}m(x){return "C"+super.m(x)}get g(){return ["C",super.g]}set g(v){super.g=v+"!"}static st(){return super.st()+1}w(k,v){super[k]=v;return super[k]}}
class D extends C{static{this.t=super.st()}}
function fn(a,b,c){return [a,b,c,arguments.length]}
function mapped(a,b){a=9;arguments[1]="m";const r=[a,b,arguments[0],arguments.length];delete arguments[0];a=4;r.push(arguments[0]);arguments.length=1;r.push(...arguments);return [r,arguments]}
function strict(a,b){"use strict";a=9;arguments[1]="m";return [a,b,arguments]}
function pass(...r){return fn.apply(this,r)}
function pass2(){return fn.apply(this,arguments)}
const o0={},o1={a:1,b:2,get c(){return this.a},set c(v){this.a=v}},o2=Object.create(o1),o3={__proto__:o2,7:1,3:2,z:3},ar=[1,,3,"x"];const ag=(function(a,b){return arguments})(5,6,7);`;

const KEYS = ["a", "b", "c", "d", "e", "f", "0", "1", "2", "7", "40", "length", "x-y", "constructor", "toString"];
const OBJECTS = ["o0", "o1", "o2", "o3", "ar", "ag", "C", "C.prototype", "D.prototype", "Object.create(o1)", "fn"];
const DEFINED = NODE_DECIDES ? OBJECTS.filter((o) => o !== "ag") : OBJECTS;
const LITERALS = ["1", "-3", '"s"', "null", "undefined", "true", "2.5", "[1,2]", "({z:1})", "()=>7"];
const WRONG = ["null", "undefined", "5", '"q"', "({})", "Symbol.iterator", "o1", "C", "(()=>1)", "[1]"];
const SPREADS = ["...ar", "...ag", '..."ab"', "...[]", "...new Set([1,2])"];
const DESCRIPTORS = [
  "value:1", "value:2,enumerable:true,configurable:true", "get(){return 3},configurable:true", "writable:false",
  "value:4,writable:true",
];
const LISTS = ["ar", "ag", '"h\u00e9llo"', "new Set([1,2,3,4])", "new Map([[1,2],[3,4]])", "[1,2]", "o0"];
const MEMBERS = [
  "", "constructor(){}", "constructor(){super();this.x=1}", "constructor(){return {y:1}}", "constructor(){super();super()}",
  "constructor(){return 1}", "#x=1;static has(o){return o.#x}", "static #y=2;static has(){return E.#y=3}",
  "get #z(){return 1}static has(o){o.#z=2}", "static name=4", 'static ["prototype"]=4', "get a(){return super.a}",
  "get b(){return super.a}",
];

let state = 1;
const rnd = (n) => {
  state = (state * 1103515245 + 12345) & 0x7fffffff;
  return (state >> 8) % n;
};
const pick = (list) => list[rnd(list.length)];
const many = (n, make) => Array.from({ length: n }, make).join(",");
const lit = () => pick(LITERALS);
const obj = () => pick(OBJECTS);
const key = () => {
  const c = rnd(6);
  if (c < 2) return JSON.stringify(pick(KEYS));
  return c === 2 ? "sy" : c === 3 ? "s2" : c === 4 ? String(rnd(12)) : `"k${rnd(30)}"`;
};
const args = () => many(rnd(6), () => (rnd(7) < 5 ? pick(SPREADS) : lit()));
const property = () => pick([
  () => `...${obj()}`, () => `[${key()}]:${lit()}`, () => `get [${key()}](){return 1}`, () => `set [${key()}](v){}`,
  () => `${pick("abcd")}:${lit()}`, () => `[${key()}](){}`, () => (NODE_DECIDES ? '["q"]:2' : '"q":2'),
])();
const walk = () => {
  const [o, k] = [obj(), key()];
  const change = pick([";", `delete ${o}[${k}]`, `${o}[${k}]=1`]);
  return `(()=>{const l=[];for(const k in ${o}){l.push(k);if(l.length==${rnd(4) + 1}){${change}}}return l})()`;
};
const closed = () => {
  const change = pick([
    "delete z.a", "z.a=2", "z.g=3", "z.n=1", "z[sy]=2", "delete z[0]", "z[0]=2", "z[1]=2", `z[${key()}]=2`,
  ]);
  const how = pick(["freeze", "seal", "preventExtensions"]);
  return `(()=>{"use strict";const z=Object.${how}({a:1,get g(){return 2},[sy]:1,0:1});${change};return z})()`;
};
const heir = () => {
  const above = pick(["null", "B", "fn", "5", "(()=>1)", "C", ...WRONG]);
  const asked = pick(["new E", "{}", "1"]);
  return `(()=>{class E extends (${above}){${pick(MEMBERS)}};return [new E,E.name,E.has&&E.has(${asked})]})()`;
};
const grown = () => {
  const names = [..."abcdefghijklmnopqrs"], from = rnd(7), first = names.slice(0, from), more = names.slice(from, from + 1 + rnd(12));
  const body = first.map((x) => `this.${x}=i;`).join("") + pick(["", "if(i==3)this.z=1;", "this[0]=i;"]);
  const maker = pick([`function M(i){${body}}`, `class M{constructor(i){${body}}}`, `class M extends C{constructor(i){super(i);${body}}}`, `class M{${first.map((x) => x + "=1;").join("")}}`]);
  const add = (x) => pick([`m.${x}=i+${rnd(9)};`, `m.${x}=i+1;`, `m["${x}"+""]=i;`, `m[ks[${names.indexOf(x)}]]=[i];`]);
  const change = () => pick(["", "", `if(i==${rnd(30)})delete m.${pick(names)};`, `if(i==${rnd(30)})Object.defineProperty(M.prototype,"${pick(names)}",{set(v){hit++},get(){return "up"},configurable:true});`, `m[${rnd(3)}]=i;`, `if(i%7==1)Object.freeze(m);`, `if(i==9)M.prototype.${pick(names)}=5;`]);
  const order = pick(["l", "l.reverse()", "[...l.slice(9),...l.slice(0,9)]", "l.filter((x,i)=>i%2).concat(l.filter((x,i)=>i%2==0))"]);
  return `(()=>{const ks=[..."${names.join("")}"];let hit=0;${maker};const l=[];for(let i=0;i<${pick([5, 12, 40])};i++)l.push(new M(i));let i=0;for(const m of ${order}){${more.map(add).join("")}${change()}i++}return [hit,...l.filter((x,i)=>i%5==0||i==7)]})()`;
};
const STATEMENTS = [
  [4, grown],
  [4, () => `${obj()}[${key()}]=${lit()}`],
  [3, () => `delete ${obj()}[${key()}]`],
  [1, () => `${key()} in ${obj()}`],
  [1, () => `${obj()} instanceof ${pick(["B", "C", "Object", "Array", "fn", "o0"])}`],
  [1, walk],
  [1, () => `({${many(rnd(5) + 1, property)}})`],
  [1, () => `(()=>{const {a,[${key()}]:q,...r}=${obj()};return [a,q,r]})()`],
  [1, () => `(()=>{const [a,,b="d",...r]=${pick(LISTS)};return [a,b,r]})()`],
  [1, () => `${pick(["fn", "mapped", "strict", "pass", "pass2"])}(${args()})`],
  [1, () => `new ${pick(["B", "C", "D", "fn", "mapped"])}(${args()})`],
  [1, () => `new C(${args()}).${pick(["m(1)", "g", `w(${key()},3)`, "bump()", "g=4"])}`],
  [1, () => `${pick("BCD")}.${pick(["st()", `has(${obj()})`, "s=7", "t", "has(new D)"])}`],
  [1, () => `[${args()}]`],
  [1, () => `Object.defineProperty(${pick(DEFINED)},${key()},{${pick(DESCRIPTORS)}})`],
  [1, () => `(${obj()}[${key()}]??=${lit()})`],
  [1, () => `${obj()}[${key()}]`],
  [1, () => `Object.keys(${obj()})`],
  [1, () => `o${rnd(4)}.${pick("abcde")}=${lit()}`],
  [1, () => `(()=>{"use strict";return delete ${obj()}[${key()}]})()`],
  [1, () => `(()=>{"use strict";${obj()}[${key()}]=${lit()}})()`],
  [1, obj],
  [1, () => `(()=>{const ${pick(["{a}", "[a,b]", "{a:{b}}", "[[a]]", "{...a}", "[...a]", `{[${key()}]:a}`])}=${pick(WRONG)};return a})()`],
  [1, () => `${pick(["B", "C", "B.prototype.bump", "C.prototype.m", "D.st", "fn"])}.call(${pick([...WRONG, "new C", "new B(1)"])},${lit()})`],
  [1, () => `${key()} in ${pick(WRONG)}`],
  [1, () => `${obj()} instanceof ${pick(WRONG)}`],
  [1, () => `fn(...${pick(WRONG)})`],
  [1, () => `new (${pick(WRONG)})(...ar)`],
  [2, closed],
  [2, heir],
].flatMap(([times, make]) => Array(times).fill(make));

const program = (seed) => {
  state = seed * 7919 + 1;
  const lines = [PRELUDE];
  for (let n = 20 + rnd(40); n > 0; n--) {
    const text = `T(()=>(${pick(STATEMENTS)()}));`;
    lines.push(rnd(20) < 3 ? `for(let i=0;i<${pick([3, 40])};i++)${text}` : text);
  }
  lines.push("T(()=>[o0,o1,o2,o3,ar,ag]);", 'console.log("END");');
  return lines.join("\n");
};

const run = ([engine, ...options], file) => new Promise((done) => {
  const child = spawn(engine, [...options, file], { timeout: TIMEOUT });
  let out = "";
  child.stdout.on("data", (text) => (out += text));
  child.stderr.on("data", (text) => (out += text));
  child.on("error", (e) => done({ status: e.code, out }));
  child.on("close", (status, signal) => done({ status: signal ?? status, out: seen(out) }));
});

const folder = mkdtempSync(join(tmpdir(), "day-objects-"));
const differences = [];
let next = Number(first);
const work = async () => {
  while (next <= Number(last)) {
    const seed = next++;
    const file = join(folder, "p" + seed + ".js");
    writeFileSync(file, program(seed));
    const [a, b] = await Promise.all([run([day, ...flags], file), run(REFERENCE, file)]);
    if (b.out.endsWith("END\n") && a.status === b.status && a.out === b.out) continue;
    const [x, y] = [a.out.split("\n"), b.out.split("\n")];
    const at = x.findIndex((line, i) => line !== y[i]);
    differences.push({ seed, file, status: [a.status, b.status], day: x[at]?.slice(0, 200), reference: y[at]?.slice(0, 200) });
  }
};
await Promise.all(Array.from({ length: WORKERS }, work));
for (const d of differences.slice(0, SHOWN)) console.log(d);
console.log(`${Number(last) - Number(first) + 1} programs, ${differences.length} differ`);
process.exit(differences.length ? 1 : 0);
