import vm from "node:vm";
import { readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

const [mode, ...files] = process.argv.slice(2);
const hidden = (name, value) => Object.defineProperty(globalThis, name, { value, writable: true, configurable: true });
hidden("print", (...args) => console.log(args.map(String).join(" ")));
hidden("$262", {
  global: globalThis,
  gc: globalThis.gc,
  evalScript: (source) => vm.runInThisContext(source),
  detachArrayBuffer: (buffer) => (structuredClone(buffer, { transfer: [buffer] }), null),
  drainJobs: vm.runInThisContext("(function(){ %PerformMicrotaskCheckpoint(); })"),
});
function fail(phase, e) {
  let name = "", message = "unprintable exception";
  try { name = e.constructor.name; } catch {}
  try { message = String(e); } catch {}
  process.stdout.write(`\x1f${phase}\t${name}\t${message.replaceAll("\n", " ")}\n`);
  process.exit(1);
}
process.on("unhandledRejection", () => {});
process.on("uncaughtException", (e) => fail("runtime", e));
for (const [i, file] of files.entries()) {
  if (mode === "module" && i === files.length - 1) {
    await import(pathToFileURL(file)).catch((e) => fail(e instanceof SyntaxError ? "parse" : "runtime", e));
    break;
  }
  let script;
  try {
    script = new vm.Script(readFileSync(file, "utf8"), { filename: file, importModuleDynamically: vm.constants.USE_MAIN_CONTEXT_DEFAULT_LOADER });
  } catch (e) { fail("parse", e); }
  try { script.runInThisContext(); } catch (e) { fail("runtime", e); }
}
