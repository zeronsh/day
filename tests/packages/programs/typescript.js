const ts = require("typescript");
const libs = { "lib.es5.d.ts": require("text:typescript/lib/lib.es5.d.ts"), "lib.decorators.d.ts": require("text:typescript/lib/lib.decorators.d.ts"), "lib.decorators.legacy.d.ts": require("text:typescript/lib/lib.decorators.legacy.d.ts") };

const files = {
  "shapes.ts": "export interface Shape { readonly kind: string; area(): number }\nexport abstract class Base implements Shape { abstract readonly kind: string; abstract area(): number; toString() { return `${this.kind}:${this.area().toFixed(2)}`; } }\nexport class Circle extends Base { readonly kind = 'circle' as const; constructor(private r: number) { super(); } area() { return Math.PI * this.r ** 2; } }\nexport class Rect extends Base { readonly kind = 'rect' as const; constructor(public w: number, public h: number) { super(); } area() { return this.w * this.h; } }\nexport type Any = Circle | Rect;\nexport enum Color { Red = 1, Green = Red << 1, Blue = 'b' as any }\n",
  "util.ts": "export type DeepReadonly<T> = T extends (infer U)[] ? readonly DeepReadonly<U>[] : T extends object ? { readonly [K in keyof T]: DeepReadonly<T[K]> } : T;\nexport type Paths<T> = T extends object ? { [K in keyof T & string]: K | `${K}.${Paths<T[K]>}` }[keyof T & string] : never;\nexport function groupBy<T, K extends string>(items: readonly T[], key: (item: T) => K): Partial<Record<K, T[]>> { const out: Partial<Record<K, T[]>> = {}; for (const item of items) { (out[key(item)] ??= []).push(item); } return out; }\nexport async function* walk<T>(xs: Iterable<T>) { for (const x of xs as any as T[]) yield x; }\nexport const pick = <T, K extends keyof T>(o: T, ...ks: K[]) => ks.reduce((r, k) => ({ ...r, [k]: o[k] }), {} as Pick<T, K>);\n",
  "main.ts": "import { Any, Circle, Rect, Color } from './shapes';\nimport { DeepReadonly, Paths, groupBy, pick } from './util';\nconst shapes: Any[] = [new Circle(1), new Rect(2, 3)];\nconst groups = groupBy(shapes, s => s.kind);\ngroups.circle?.map(c => c.w);\ntype Cfg = { a: { b: number; c: string[] }; d?: boolean };\nconst p: Paths<Cfg> = 'a.x';\nconst ro: DeepReadonly<Cfg> = { a: { b: 1, c: ['x'] } };\nro.a.b = 2;\nfunction area(s: Any): number { switch (s.kind) { case 'circle': return s.area(); case 'rect': return s.w; default: const never: never = s; return never; } }\nconst n: string = area(shapes[0]!) + Color.Green;\npick({ x: 1, y: 'z' }, 'x', 'q');\nlet u; u = 1; u.toUpperCase();\nexport default class<T> { static #count = 0; @dec m(this: T) { return shapes?.[0]?.area() ?? 0; } }\nfunction dec(t: any, c: ClassMethodDecoratorContext) { return t; }\nfor (const [k, v] of [['a', 1]] as const) v.foo;\nexport { area };\n",
};

module.exports = function () {
  const js = require("text:rxjs/dist/bundles/rxjs.umd.js");
  const tree = ts.createSourceFile("rxjs.js", js, ts.ScriptTarget.ES2022, true, ts.ScriptKind.JS);
  let nodes = 0;
  (function walk(n) { nodes++; ts.forEachChild(n, walk); })(tree);
  show("nodes", [nodes, tree.parseDiagnostics.length]);
  show("printed", ts.createPrinter({ removeComments: true }).printFile(tree));
  const down = ts.transpileModule(files["util.ts"] + files["main.ts"], { compilerOptions: { target: ts.ScriptTarget.ES5, module: ts.ModuleKind.CommonJS, downlevelIteration: true } });
  show("es5", down.outputText);
  const sources = { ...libs, ...files }, written = {};
  const options = { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.ESNext, moduleResolution: ts.ModuleResolutionKind.Classic, strict: true, noImplicitAny: true, declaration: true, lib: ["lib.es5.d.ts"], types: [], sourceMap: true };
  const host = {
    getSourceFile: (name, target) => { const base = name.split("/").pop(); return sources[base] === undefined ? undefined : ts.createSourceFile(name, sources[base], target, true); },
    getDefaultLibFileName: () => "lib.es5.d.ts", getDefaultLibLocation: () => "/", writeFile: (name, text) => { written[name] = text; }, getCurrentDirectory: () => "/", getCanonicalFileName: (f) => f,
    useCaseSensitiveFileNames: () => true, getNewLine: () => "\n", fileExists: (f) => sources[f.split("/").pop()] !== undefined, readFile: (f) => sources[f.split("/").pop()], directoryExists: () => true, getDirectories: () => [],
  };
  const program = ts.createProgram(["/main.ts"], options, host);
  const all = ts.getPreEmitDiagnostics(program);
  show("diagnostics", all.map((d) => [d.file && d.file.fileName, d.start, d.code, ts.flattenDiagnosticMessageText(d.messageText, " / ")]));
  program.emit();
  for (const name of Object.keys(written).sort()) show(name, written[name]);
  const checker = program.getTypeChecker(), types = [];
  ts.forEachChild(program.getSourceFile("/main.ts"), (n) => { if (ts.isVariableStatement(n)) for (const d of n.declarationList.declarations) types.push(d.name.getText() + ": " + checker.typeToString(checker.getTypeAtLocation(d))); });
  show("types", types);
};
