const ts = require("typescript");
const libs = { "lib.es5.d.ts": require("text:typescript/lib/lib.es5.d.ts"), "lib.es2015.core.d.ts": require("text:typescript/lib/lib.es2015.core.d.ts"), "lib.es2015.collection.d.ts": require("text:typescript/lib/lib.es2015.collection.d.ts"), "lib.es2015.iterable.d.ts": require("text:typescript/lib/lib.es2015.iterable.d.ts"), "lib.es2015.symbol.d.ts": require("text:typescript/lib/lib.es2015.symbol.d.ts"), "lib.es2015.promise.d.ts": require("text:typescript/lib/lib.es2015.promise.d.ts"), "lib.es2015.proxy.d.ts": require("text:typescript/lib/lib.es2015.proxy.d.ts"), "lib.es2015.reflect.d.ts": require("text:typescript/lib/lib.es2015.reflect.d.ts"), "lib.es2015.symbol.wellknown.d.ts": require("text:typescript/lib/lib.es2015.symbol.wellknown.d.ts"), "lib.es2018.asynciterable.d.ts": require("text:typescript/lib/lib.es2018.asynciterable.d.ts"), "lib.decorators.d.ts": require("text:typescript/lib/lib.decorators.d.ts"), "lib.decorators.legacy.d.ts": require("text:typescript/lib/lib.decorators.legacy.d.ts") };
const project = require("tree:rxjs/src/internal"), store = require("tree:immer/src");

module.exports = function () {
  const sources = {}, written = {};
  for (const name in libs) sources["/lib/" + name] = libs[name];
  for (const name in project) if (!name.startsWith("testing") && !name.startsWith("ajax")) sources["/rx/internal/" + name] = project[name];
  for (const name in store) sources["/immer/" + name] = store[name];
  const directories = new Set(Object.keys(sources).flatMap((f) => f.split("/").map((_, i, a) => a.slice(0, i).join("/") || "/")));
  const parsed = new Map();
  const options = { target: ts.ScriptTarget.ES5, module: ts.ModuleKind.CommonJS, moduleResolution: ts.ModuleResolutionKind.Node10, strict: true, declaration: true, downlevelIteration: true, lib: Object.keys(libs), types: [], sourceMap: true };
  const host = {
    getSourceFile(name, target) { if (sources[name] === undefined) return undefined; if (!parsed.has(name)) parsed.set(name, ts.createSourceFile(name, sources[name], target, true)); return parsed.get(name); },
    getDefaultLibFileName: () => "/lib/lib.es5.d.ts", getDefaultLibLocation: () => "/lib", writeFile: (name, text) => { written[name] = text; }, getCurrentDirectory: () => "/", getCanonicalFileName: (f) => f,
    useCaseSensitiveFileNames: () => true, getNewLine: () => "\n", fileExists: (f) => sources[f] !== undefined, readFile: (f) => sources[f], directoryExists: (d) => directories.has(d), getDirectories: () => [],
  };
  const roots = Object.keys(sources).filter((f) => f.startsWith("/rx/internal/operators/") || f === "/immer/immer.ts");
  const program = ts.createProgram(roots, options, host);
  const all = ts.getPreEmitDiagnostics(program);
  show("diagnostics", all.map((d) => [d.file && d.file.fileName, d.start, d.code, ts.flattenDiagnosticMessageText(d.messageText, " / ")]));
  program.emit();
  show("files", [program.getSourceFiles().length, Object.keys(written).length]);
  show("output", Object.keys(written).sort().map((name) => name + "\n" + written[name]).join("\n"));
};
