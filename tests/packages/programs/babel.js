const Babel = require("@babel/standalone");
const rxjs = require("text:rxjs/dist/bundles/rxjs.umd.js"), yaml = require("text:js-yaml/dist/js-yaml.js");

const modern = "import React, { useState as s } from 'react'; export * from './x'; const { a, ...rest } = await_ ?? {}; class A extends B { #p = 1; static q = () => this; static { this.r = 1; } get z() { return this.#p?.[a]; } async *gen(x = 1, ...y) { for await (const v of x) yield* v; } @dec m() { super.m(...arguments); } }\nexport const C = ({ id, ...p }) => <div {...p} key={id} data-x=\"1\">{[1, 2].map((i) => <C id={i ** 2} />)}text &amp; more<></></div>;\nlabel: for (const [k, v] of Object.entries(rest)) { let c = () => k + v; if (c()) continue label; }\nexport default async (n) => { const t = `a${n}b`; x ||= y; x &&= 1n; try { await t; } catch { return tag`q${1}\\n`; } };\n";

module.exports = function () {
  show("yaml es5", Babel.transform(yaml, { presets: [["env", { targets: { ie: "11" }, modules: false }]], compact: true, sourceType: "script" }).code);
  show("rxjs", Babel.transform(rxjs, { presets: ["env"], comments: false, sourceType: "script" }).code);
  const options = { presets: [["env", { targets: { ie: "11" } }], "react"], plugins: [["proposal-decorators", { version: "2023-11" }]], sourceMaps: true, filename: "m.js" };
  const r = Babel.transform(modern, options);
  show("modern", r.code);
  show("map", r.map.mappings);
  show("ts", Babel.transform("enum E { A, B = 'x' } namespace N { export const a = 1; } class P<T> { constructor(private x: T, readonly y?: number) {} } export type Q = P<number>; let z = <any>f<string>(1)!; export { N, E };", { presets: ["typescript", "env"], filename: "a.ts" }).code);
  const names = [];
  Babel.transform("function f(a) { let b = a; return () => b + c; }", { plugins: [() => ({ visitor: { Identifier(path) { names.push([path.node.name, path.key, !!path.scope.getBinding(path.node.name)]); } } })] });
  show("visited", names);
  for (const bad of ["let a; let a;", "class { }", "a?.b = 1", "return"]) try { Babel.transform(bad, {}); } catch (e) { show("error", [e.code, e.message, e.loc]); }
};
