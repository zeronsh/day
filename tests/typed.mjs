import { spawnSync } from "node:child_process";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { NODE_DECIDES, REFERENCE, seen } from "./reference.mjs";

const [day = "build/day-release", first = "1", last = "40"] = process.argv.slice(2);
const KINDS = ["Int8", "Uint8", "Uint8Clamped", "Int16", "Uint16", "Int32", "Uint32", ...(NODE_DECIDES ? [] : ["Float16"]), "Float32", "Float64"];
const K = KINDS.map((k) => k + "Array");
const D = KINDS.filter((k) => k !== "Uint8Clamped");
const LINES = 260;

let state = 1;
const rnd = (n) => {
  state = (state * 1103515245 + 12345) & 0x7fffffff;
  return (state >> 8) % n;
};
const pick = (list) => list[rnd(list.length)];
const val = () => pick([
  () => rnd(9), () => -rnd(200), () => rnd(70000), () => rnd(5000) / 8, () => "1e" + rnd(30), () => (NODE_DECIDES ? "7" : "NaN"), () => "-0",
  () => (NODE_DECIDES ? "1e30" : "Infinity"), () => "-1e" + rnd(12), () => (NODE_DECIDES ? "[]" : "undefined"), () => `"${rnd(300)}"`, () => "null",
])();
const idx = () => pick([
  () => rnd(20), () => -rnd(20), () => "undefined", () => rnd(40) / 3, () => "NaN", () => "1e9", () => "-Infinity", () => '"2"',
])();
const key = () => pick([
  () => rnd(18), () => `"${rnd(18)}"`, ...["-0", "foo", "01", "NaN", "1e3", "Infinity", "length", "4294967295"].map((k) => () => `"${k}"`),
  () => "-1", () => "1.5", () => "1e10", () => "Symbol.iterator",
])();
const arr = () => `[${Array.from({ length: rnd(14) }, val)}]`;
const a = () => `A[${rnd(12)}]`;

const METHODS = [
  ()=>`${a()}.fill(${val()},${idx()},${idx()})`,
  ()=>`${a()}.set(${a()},${idx()})`,
  ()=>`${a()}.set(${arr()},${idx()})`,
  ()=>`${a()}.slice(${idx()},${idx()})`,
  ()=>`A[${rnd(8)}]=${a()}.subarray(${idx()},${idx()})`,
  ()=>`${a()}.copyWithin(${idx()},${idx()},${idx()})`,
  ()=>`${a()}.reverse()`,
  ()=>`${a()}.sort()`,
  ()=>`${a()}.sort(down)`,
  ()=>`${a()}.indexOf(${val()},${idx()})`,
  ()=>`${a()}.lastIndexOf(${val()},${idx()})`,
  ()=>`${a()}.lastIndexOf(${val()})`,
  ()=>`${a()}.includes(${val()},${idx()})`,
  ()=>`new ${pick(K)}(${a()})`,
  ()=>`new ${pick(K)}(${a()}.buffer,${rnd(5)*4},${rnd(4)})`,
  ()=>`${a()}.toSorted()`,
  ()=>`${a()}.toReversed()`,
  ()=>`${a()}.with(${idx()},${val()})`,
  ()=>`${a()}.at(${idx()})`,
  ()=>`${a()}[${rnd(16)}]=${val()}`,
  ()=>`${a()}[${idx()}]`,
  ()=>`rb.resize(${rnd(65)})`,
  ()=>`${a()}.map(x=>x*${rnd(9)}/2)`,
  ()=>`${a()}.filter(x=>x>${rnd(9)})`,
  ()=>`${a()}.join(${pick(['""','"--"','undefined','";"'])})`,
  ()=>`${pick(K)}.from(${a()})`,
  ()=>`${pick(K)}.from(${arr()},x=>x+1)`,
  ()=>`${pick(K)}.of(${val()},${val()})`,
  ()=>`Array.from(${a()}).length`,
  ()=>`${a()}.toString()`,
  ()=>`[...${a()}].join()`,
  ()=>`${a()}.reduceRight((p,x)=>p+x,"")`,
  ()=>`${a()}.findLastIndex(x=>x>${rnd(50)})`,
  ()=>`Uint8Array.prototype.toHex.call(${a()})`,
  ()=>`Uint8Array.prototype.toBase64.call(${a()},{alphabet:"${pick(["base64","base64url","x"])}",omitPadding:${rnd(2)}})`,
  ()=>`Uint8Array.fromBase64("${Array.from({length:rnd(12)},()=>pick([..."ABzx09+/-_= =é"])).join("")}",{lastChunkHandling:"${pick(["loose","strict","stop-before-partial"])}"})`,
  ()=>`JSON.stringify(${a()}.setFromHex("${Array.from({length:rnd(9)*2},()=>pick([..."0123456789abcdefABCDEFg"].slice(0,rnd(8)?22:23))).join("")}"))`,
];

const PROPERTIES = [
  ()=>`Object.keys(${a()}).join()`,
  ()=>`Object.getOwnPropertyNames(${a()}).join()`,
  ()=>`JSON.stringify(Object.getOwnPropertyDescriptor(${a()},${key()}))`,
  ()=>`s(Object.defineProperty(${a()},${key()},{value:${val()}${pick(["",",writable:true",",enumerable:true,writable:true,configurable:true",",configurable:false"])}}))`,
  ()=>`Reflect.set(${a()},${key()},${val()},${a()})`,
  ()=>`Reflect.set({},${key()},${val()},${a()})`,
  ()=>`Reflect.defineProperty(${a()},${key()},{value:${val()}})`,
  ()=>`Reflect.deleteProperty(${a()},${key()})`,
  ()=>`${key()} in ${a()}`,
  ()=>`Object.prototype.hasOwnProperty.call(${a()},${key()})`,
  ()=>`${a()}[${key()}]`,
  ()=>`${a()}[${key()}]=${val()}`,
  ()=>`(function(){"use strict";${a()}[${key()}]=${val()};delete ${a()}[${key()}]})()`,
  ()=>`(o=Object.create(${a()}),o[${key()}]=${val()},JSON.stringify(o)+Object.keys(o))`,
  ()=>`JSON.stringify(${a()})`,
  ()=>`JSON.stringify(Object.assign({},${a()}))`,
  ()=>`rb.resize(${rnd(65)})`,
  ()=>`rb=rb.${pick(["transfer","transferToFixedLength"])}(${pick(["",rnd(70)])})`,
  ()=>`A[${8+rnd(4)}]=new ${pick(K)}(rb,${rnd(3)*8}${pick(["",","+rnd(4)])})`,
  ()=>`dv=new DataView(rb,${idx()}${pick(["",","+idx()])})`,
  ()=>`dv.get${pick(D)}(${idx()},${rnd(2)})`,
  ()=>`dv.set${pick(D)}(${idx()},${val()},${pick([0,1,'"x"',"undefined"])})`,
  ()=>`(()=>{try{return [dv.byteLength,dv.byteOffset].join()}catch{return "0,0"}})()`,
  ()=>`new Uint8Array(rb.slice(${idx()},${idx()}))`,
  ()=>`[rb.byteLength,rb.maxByteLength,rb.resizable,rb.detached].join()`,
  ()=>`(rb=new ArrayBuffer(${rnd(60)},{maxByteLength:${rnd(100)}})).byteLength`,
  ()=>`${a()}.with(${NODE_DECIDES ? rnd(20) : idx()},{valueOf(){rb.resize(${rnd(65)});return ${rnd(9)}}})`,
  ()=>`${a()}.fill({valueOf(){rb.resize(${rnd(65)});return ${rnd(9)}}},${idx()})`,
  ()=>`${a()}.map((x,i)=>{if(i==1)rb.resize(${rnd(65)});return x})`,
  ()=>`${a()}.sort((x,y)=>{rb.resize(${rnd(65)});return down(y,x)})`,
  ()=>`${a()}.set({length:${rnd(4)},get 0(){rb.resize(${rnd(65)});return 7},1:5${NODE_DECIDES ? ",2:6,3:1" : ""}})`,
  ()=>`${a()}.slice({valueOf(){rb.resize(${rnd(65)});return ${rnd(3)}}})`,
  ()=>`${a()}.copyWithin(${rnd(5)},{valueOf(){rb.resize(${rnd(65)});return ${rnd(5)}}})`,
  ()=>`${a()}.indexOf(0,{valueOf(){rb.resize(${rnd(65)});return ${rnd(5)}}})`,
  ()=>`${a()}.includes(undefined,{valueOf(){rb.resize(${rnd(65)});return ${rnd(5)}}})`,
  ()=>`${a()}.join({toString(){rb.resize(${rnd(65)});return "/"}})`,
  ()=>`{let q=[];for(let x of ${a()}){q.push(x);if(q.length==2)rb.resize(${rnd(65)});}q}`.replace(/^\{/,"(()=>{").replace(/q\}$/,"return q.join()})()"),
];

const PRELUDE = `
function s(a) { return a.constructor.name + "(" + a.length + "," + a.byteOffset + ")[" + (a.length > 1e6 ? "long" : Array.prototype.join.call(a)) + "]" }
function t(f) { try { var r = f(); return r && r.buffer ? s(r) : String(r) } catch (e) { return e.name + ": " + e.message } }
var rb = new ArrayBuffer(32, { maxByteLength: 64 }), dv = new DataView(new ArrayBuffer(9)), o;
function down(x, y) { return (y > x) - (y < x) || (x !== x) - (y !== y) }
`;

function script(seed, cases) {
  state = seed;
  const views = "new Uint8Array(rb, 3), new Int16Array(rb), new Int32Array(rb, 4, 2), new Float32Array(rb, 8, 3)";
  let text = `${PRELUDE}var A = [${Array.from({ length: 8 }, () => `new ${pick(K)}(${arr()})`)}, ${views}];\n`;
  for (let i = 0; i < LINES; i++) {
    text += `print(${i}, t(() => ${pick(cases)()}));\n`;
    if (i % 20 === 0) text += "A.forEach((a) => print(t(() => s(a))));\n";
  }
  return text + 'print("END");\n';
}

const folder = mkdtempSync(join(tmpdir(), "day-typed-"));
const run = ([engine, ...options], file) => spawnSync(engine, [...options, file], { encoding: "utf8", timeout: 20000, maxBuffer: 1 << 28 });
let compared = 0;
let failed = 0;
for (let seed = +first; seed <= +last; seed++) {
  for (const [name, cases] of Object.entries({ methods: METHODS, properties: PROPERTIES })) {
    const file = join(folder, `${name}${seed}.js`);
    writeFileSync(file, script(seed, cases));
    const [x, y] = [run([day], file), run(REFERENCE, file)];
    if (!y.stdout.endsWith("END\n")) {
      console.log(`SKIP ${file}: the reference did not finish`);
      continue;
    }
    compared++;
    if (seen(x.stdout) === seen(y.stdout)) continue;
    failed++;
    const [p, q] = [seen(x.stdout).split("\n"), seen(y.stdout).split("\n")];
    const at = q.findIndex((line, i) => line !== p[i]);
    console.log(`FAIL ${file}\n  ${p[at]}\n  ${q[at]}\n  ${x.stderr.slice(0, 300)}`);
  }
}
console.log(`${compared} scripts compared, ${failed} differ`);
process.exit(failed || !compared ? 1 : 0);
