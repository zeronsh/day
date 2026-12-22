import { readFileSync, readdirSync } from "node:fs";
import { join, relative } from "node:path";

function walk(dir, keep, out = []) {
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    const path = join(dir, e.name);
    if (e.isDirectory()) walk(path, keep, out);
    else if (keep.test(e.name)) out.push(path);
  }
  return out;
}

const MISSING = /\b(WebAssembly|Intl|Temporal|WasmModuleBuilder|SharedWorker)\b/;

function skipByText(rules, text) {
  for (const [why, pattern] of rules) {
    const m = pattern.exec(text);
    if (m) return why.replace("$1", m[1] ?? m[0]);
  }
}

function shim(here, name) {
  return `(0, eval)(${JSON.stringify(readFileSync(join(here, name), "utf8"))});`;
}

function embed(text, inner) {
  return `$262.evalScript(${JSON.stringify(inner(text))})`;
}

const V8_NOOP = new Set(`PrepareFunctionForOptimization OptimizeFunctionOnNextCall OptimizeMaglevOnNextCall NeverOptimizeFunction OptimizeOsr
DeoptimizeFunction DeoptimizeNow HeapObjectVerify CompileBaseline EnsureFeedbackVectorForFunction ClearFunctionFeedback TurbofanStaticAssert
AssertEscapeAnalysisElided AssertPeeled AssertNotPeeled DisableEagerInlining WaitForBackgroundOptimization FinalizeOptimization DisableOptimizationFinalization
DebugPrint SetAllocationTimeout SimulateNewspaceFull ToFastProperties BaselineOsr OptimizeObjectForAddingMultipleProperties NormalizeElements
MajorGCForCompilerTesting ForceFlush BenchMaglev BenchTurbofan PretenureAllocationSite SystemBreak ScheduleGCInStackCheck UnblockConcurrentRecompilation
CollectGarbage ClearMegamorphicStubCache PrepareForOptimization AssertNotEscaped VerifyType CheckTurboshaftTypeOf TurboshaftTypeAssert`.split(/\s+/));
const V8_SHIM = new Set(`ArrayBufferDetach PerformMicrotaskCheckpoint StringMaxLength MaxSmi IsSmi ConstructConsString ConstructSlicedString ConstructThinString
ConstructInternalizedString InternalizeString FlattenString AllocateHeapNumber AllocateHeapNumberWithValue GetOptimizationStatus IsTurbofanEnabled IsMaglevEnabled
IsSparkplugEnabled Is Equal ToLength ToNumber ToString ToName Call LessThan GreaterThan LessThanOrEqual GreaterThanOrEqual NotEqual IsBeingInterpreted
CurrentFrameIsTurbofan ActiveTierIsMaglev ActiveTierIsTurbofan ActiveTierIsIgnition IsConcurrentRecompilationSupported ArrayBufferMaxByteLength IsJSReceiver
GetUndetectable IsDictPropertyConstTrackingEnabled EnqueueMicrotask`.split(/\s+/));
const V8_CHECK = /\bassert(?:True|False|Equals|Unoptimized|Optimized)\(\s*!?%(?:HaveSameMap|Has\w+|\w+Protector|IsTurboFanFunction|IsDictPrototypesEnabled|IsInternalizedString|Regexp\w+|InYoungGeneration|IsSameHeapObject|\w+IntrinsicsEnabled|StringIsFlat)\((?:[^()]|\([^()]*\))*\)(?:,[^;]*)?\);?/g;
const V8_KNOWN = new RegExp(`%(${[...V8_NOOP, ...V8_SHIM].join("|")})(?=\\()`, "g");
const V8_CALL = /(^|[^\w$)\]\s%]|\b(?:return|await|yield|typeof|else|in|of|void)\b|[;{}\n])(\s*)%([A-Z]\w*)(?=\()/g;

function v8Text(root) {
  return function text(source) {
    return source.replace(/%_(?=[A-Z]\w*\()/g, "%").replace(V8_CHECK, ";").replace(V8_KNOWN, "$$n.$1").replace(V8_CALL, "$1$2$$n.$3")
      .replace(/(?:d8\.file\.execute|\bload)\((['"])([^'"]*)\1\)/g, (_, q, path) => embed(readFileSync(join(root, path.startsWith("test/") ? path : join("test/mjsunit", path)), "utf8"), text));
  };
}

const STACK_READS = ["function.caller and function.arguments", /\b(?!Reflect|Object)\w+\.(?:caller\b|arguments\b(?!\s*=[^=]))/];
const LOCALE = ["locale data", /\.toLocale(?!String\(\))\w*\(|\.localeCompare\(/];

const V8_RULES = [
  STACK_READS,
  LOCALE,
  ["$1", MISSING],
  ["several realms", /\bRealm\./],
  ["workers", /\bnew Worker\b/],
  ["d8.$1", /\bd8\.(?!file\.execute)(\w+)/],
  ["Debug API", /\bDebug\b\.|\bDebugWrapper\b/],
  ["V8 stack trace API", /\b(?:prepareStackTrace|captureStackTrace|stackTraceLimit|getEvalOrigin|\.stack\b)/],
  ["V8 externalized strings", /\bexternalizeString|createExternalizableString/],
  ["sandbox testing API", /\bSandbox\b/],
];

function v8Prepare(root, write, here) {
  const base = join(root, "test/mjsunit"), text = v8Text(root);
  const helpers = /(?:modules-skip|\/skip|shadowrealm-skip|-helpers?\.js$|mjsunit\.js$|mjsunit_suppressions|wasm-module-builder|allocation-site-info|serialize-deserialize-now)/;
  const preload = [write("$pre.js", shim(here, "v8-natives.js")), write("$mjsunit.js", text(readFileSync(join(base, "mjsunit.js"), "utf8"))), write("$post.js", shim(here, "v8.js"))];
  const tests = [];
  for (const file of walk(base, /\.m?js$/).sort()) {
    const path = relative(base, file), source = readFileSync(file, "utf8");
    let out = source, skip;
    try { out = text(source); } catch { skip = "missing helper file"; }
    const target = write(path, out);
    if (helpers.test(path)) continue;
    if (path.startsWith("wasm/")) skip = "WebAssembly";
    if (path.startsWith("bugs/")) skip = "expected failures of V8";
    if (/^(tools|sandbox|shared-memory|d8|asm)\//.test(path)) skip ??= `${path.split("/")[0]}/`;
    skip ??= skipByText(V8_RULES, source);
    if (!skip) {
      for (const [, name] of out.matchAll(/\$n\.(\w+)/g)) if (!V8_NOOP.has(name) && !V8_SHIM.has(name)) { skip = `natives that inspect V8 (%${name})`; break; }
      if (!skip && /(^|[^\w$)\]\s%])\s*%[A-Z]\w*\(/.test(out)) skip = "natives syntax left over";
    }
    const flags = [...source.matchAll(/^\/\/ Flags:(.*)$/gm)].map((m) => m[1]).join(" ");
    tests.push({ path, file: target, mode: /\.mjs$/.test(path) || /^\/\/ MODULE$/m.test(source) ? "module" : "sloppy", skip: skip ?? (/--(?:js-staging|sandbox-testing|expose-externalize-string|shared-)/.test(flags) ? "flags for V8 internals or proposals" : undefined) });
  }
  return { tests, preload };
}

const WEBKIT_RULES = [
  STACK_READS,
  LOCALE,
  ["$1", MISSING],
  ["several realms", /\b(?:createGlobalObject|createGlobalProxy|runString|loadString|ShadowRealm)\b/],
  ["$vm.$1", /\$vm\.(\w+)/],
  ["$262.agent", /\$262\.agent\b|\$\.agent\b/],
  ["$1", /\b(createBuiltin|createCustomGetterObject|createProxy|createImpureGetter|createRuntimeArray|createDOMJIT\w+|makeMasquerader|callerSourceOrigin|importModuleDynamically|jscStack|samplingProfiler\w+|startSamplingProfiler|generateHeapSnapshot\w*|setImpureGetterDelegate|ensureArrayStorage|readline|disassembleBase64|callMasterThread|platformSupportsSamplingProfiler|hasOwnLengthProperty|setRandomSeed|getRandomSeed|resetSuperSamplerState|isHeapBigInt|predictInt32|shadowChickenFunctionsOnStack|getHiddenValue|setHiddenValue|setElementRoot|getElement|WebAssembly|checkModuleSyntax|checkScriptSyntax|dropAllLocks|memoryUsageStatistics|OSRExit|isFinalTier|codeBlockFor|gcHeapSize|heapSize|heapCapacity|basicBlockExecutionCount|hasBasicBlockExecuted|returnTypeFor|findTypeForExpression|totalCompileTime)\s*\(/],
];

function webkitPrepare(root, write, here) {
  const base = join(root, "JSTests/stress");
  const text = (from) => (source) => source.replace(/\bload\((['"])([^'"]*)\1(?:, *['"]caller relative['"])?\)/g, (_, q, path) => embed(readFileSync(join(from, path), "utf8"), text(join(from, path, ".."))));
  const preload = [write("$shim.js", shim(here, "webkit.js"))];
  const tests = [];
  for (const file of walk(base, /\.m?js$/).sort()) {
    const path = relative(base, file), source = readFileSync(file, "utf8");
    let out = source, skip;
    try { out = text(join(file, ".."))(source); } catch { skip = "missing helper file"; }
    const target = write(path, out);
    if (path.includes("/")) continue;
    const header = source.split("\n").filter((l) => l.startsWith("//@")).join("\n");
    if (/^\/\/@ skip\s*(#.*)?$/m.test(header)) skip = "skipped by its header";
    if (/memoryHog!|mustCrash!/.test(header)) skip = /memoryHog/.test(header) ? "memoryHog" : "mustCrash";
    skip ??= skipByText(WEBKIT_RULES, source);
    tests.push({ path, file: target, mode: /\.mjs$/.test(path) || /runModules|--module|-m\b/.test(header) ? "module" : "sloppy", skip, seconds: /slow!/.test(header) ? 40 : undefined });
  }
  return { tests, preload };
}

const GECKO_RULES = [
  STACK_READS,
  LOCALE,
  ["$1", MISSING],
  ["several realms", /\b(?:newGlobal|evalcx|evalInWorker|createRealm|transplantableObject|nukeCCW|nukeAllCCWs|wrapWithProto|ShadowRealm|evalInFrame)\b/],
  ["Debugger", /\bDebugger\b/],
  ["asm.js", /\basmLink|asmCompile|isAsmJS/],
  ["shell module loader", /\b(?:parseModule|registerModule|moduleLink|moduleEvaluate|setModule\w+|compileToStencil\w*|instantiateModuleStencil)\b/],
  ["$1", /\b(saveStack|serialize|deserialize|offThread\w+|evalWithCache|cacheEntry|dis|disassemble|getLcovInfo|createIsHTMLDDA|gcstate|startgc|gcslice|finishgc|enqueueMark|getMarks|addMarkObservers|grayRoot|setMarkStackLimit|getFuseState|checkGCsWithZeal|byteSize|byteSizeOfScript|FakeDOMObject|enableTrackAllocations|enableGeckoProfiling\w*|readGeckoProfilingStack|getBacktrace|setInterruptCallback|interruptIf|timeout|getSelfHostedValue|stringRepresentation|dumpStringRepresentation|representation|setSharedObject|getSharedObject|thisFilename|options|isSameCompartment|objectGlobal|makeSerializable|getAllocationMetadata|sharedMemoryEnabled|getModuleEnvironmentValue|makeFinalizeObserver|finalizeCount|resolvePromise|settlePromiseNow|getWaitForAllPromise|streamsAreEnabled|addWatchtowerTarget|getWatchtowerLog|os|snarf|readRelativeToScript|createUserArrayBuffer|createExternalArrayBuffer|createMappedArrayBuffer|wasm\w+|enqueueJob|isRope|setDefaultLocale|getDefaultLocale|getRealmLocale|cloneAndExecuteScript|execAsync)\s*[(.]/],
];

function geckoPrepare(root, write, here) {
  const top = join(root, "js/src/jit-test"), base = join(top, "tests"), lib = join(top, "lib");
  const text = (from) => (source) => source
    .replace(/\bload\(\s*(libdir|scriptdir)\s*\+\s*(['"])([^'"]*)\2\s*\)/g, (_, dir, q, path) => embed(readFileSync(join(dir === "libdir" ? lib : from, path), "utf8"), text(from)))
    .replace(/\bloadRelativeToScript\((['"])([^'"]*)\1\)/g, (_, q, path) => embed(readFileSync(join(from, path), "utf8"), text(from)));
  const preload = [write("$shim.js", shim(here, "gecko.js"))];
  const tests = [], guards = new Map(), includes = new Map();
  const library = (path) => {
    if (!includes.has(path)) includes.set(path, write(`$lib-${path.replaceAll("/", "-")}`, text(lib)(readFileSync(join(lib, path), "utf8"))));
    return includes.get(path);
  };
  for (const file of walk(base, /\.js$/).sort()) {
    const path = relative(base, file), source = readFileSync(file, "utf8");
    const directory = path.includes("/") ? path.split("/")[0] : "";
    let out = source, skip;
    try { out = text(join(file, ".."))(source); } catch { skip = "missing helper file"; }
    const test = { path, file: write(path, out), mode: "sloppy" };
    const first = source.split("\n", 1)[0], at = first.indexOf("|jit-test|");
    const items = at < 0 ? [] : first.slice(at + 10).replace(/\*\/\s*$/, "").split(";").map((s) => s.trim());
    test.includes = [];
    for (const item of items) {
      const [, key, value] = /^([\w-]+)\s*[:=]?\s*(.*)$/.exec(item) ?? [];
      if (key === "module") test.mode = "module";
      if (key === "error") test.throws = value;
      if (key === "slow" || key === "heavy") test.seconds = 40;
      if (key === "exitstatus" || key === "crash") skip = "exit status of the shell";
      if (key === "allow-oom") skip = "out of memory simulation";
      if (key === "include") test.includes.push(library(value));
      if (key === "local-include") test.includes.push(join(file, "..", value));
      if (key === "skip-if") {
        if (!guards.has(value)) guards.set(value, write(`$guard-${guards.size}.js`, `if (${value}) $skip(${JSON.stringify("skip-if: " + value)});`));
        test.includes.push(guards.get(value));
      }
    }
    if (/^(wasm|debug|asm\.js|realms|xdr|ctypes|profiler|saved-stacks|structured-clone|decorators|coverage|heap-analysis|self-test|fuses|watchtower|resist-fingerprinting)$/.test(directory)) skip = `${directory}/`;
    if (/\boom(Test|AtAllocation|AfterAllocations)\b|\bstackTest\b|\binterruptTest\b/.test(source)) skip ??= "out of memory simulation";
    skip ??= skipByText(GECKO_RULES, source);
    if (/(ad-hack-\w*preamble|browser-shim)\.js$/.test(path)) continue;
    tests.push({ ...test, skip });
  }
  return { tests, preload };
}

function parserPrepare(root, write) {
  const tests = [];
  for (const dir of ["pass", "pass-explicit", "fail", "early"]) {
    for (const file of walk(join(root, dir), /\.js$/).sort()) {
      const path = relative(root, file);
      tests.push({ path, file: write(path, readFileSync(file)), mode: path.endsWith(".module.js") ? "module" : "sloppy", expect: dir.startsWith("pass") ? "parse" : "syntax-error", seconds: 1 });
    }
  }
  return { tests, preload: [] };
}

function jsonPrepare(root, write) {
  const tests = [];
  for (const file of walk(join(root, "test_parsing"), /\.json$/).sort()) {
    const path = relative(root, file), kind = path.split("/")[1][0], text = readFileSync(file, "utf8");
    let expected = "error";
    try { expected = JSON.stringify(JSON.parse(text)); } catch {}
    const deep = /open_array_object|100000_opening|500_nested/.test(path);
    const run = `var value, error; try { value = JSON.parse(${JSON.stringify(text)}); } catch (e) { error = e; }
if (error && !(error instanceof SyntaxError)) throw error;
if (${JSON.stringify(kind)} === "y" && error) throw new Error("rejected");
if (${JSON.stringify(kind)} === "n" && !error) throw new Error("accepted");
if (!${deep} && (error ? "error" : JSON.stringify(value)) !== ${JSON.stringify(expected)}) throw new Error("different value " + JSON.stringify(value));
`;
    tests.push({ path, file: write(path + ".js", run), mode: "sloppy" });
  }
  return { tests, preload: [] };
}

function numberPrepare(root, write, here) {
  const preload = [write("$shim.js", shim(here, "fxx.js"))], tests = [], size = 20000;
  for (const file of walk(join(root, "data"), /\.txt$/).sort()) {
    const lines = readFileSync(file, "utf8").split("\n").filter(Boolean).map((l) => l.slice(14));
    for (let i = 0; i < lines.length; i += size) {
      const path = `${relative(join(root, "data"), file)}:${i + 1}`;
      tests.push({ path, seconds: 40, file: write(path.replace(":", "-") + ".js", `$check(${JSON.stringify(lines.slice(i, i + size).join("\n"))});`), mode: "sloppy" });
    }
  }
  return { tests, preload };
}

export const SUITES = {
  json: { url: "https://github.com/nst/JSONTestSuite.git", commit: "1ef36fa01286573e846ac449e8683f8833c5b26a", paths: ["/test_parsing/"], prepare: jsonPrepare },
  parser: { url: "https://github.com/tc39/test262-parser-tests.git", commit: "0e808c74fbec780646434cad17bb22dc52461003", paths: ["/early/", "/fail/", "/pass/", "/pass-explicit/"], prepare: parserPrepare },
  numbers: { url: "https://github.com/nigeltao/parse-number-fxx-test-data.git", commit: "55d79b184b7d8fac2e143e89dc19b766ec4e54b8", paths: ["/data/*.txt"], prepare: numberPrepare },
  v8: { url: "https://github.com/v8/v8.git", commit: "2dbc7df97e52b39fa9fa2130fc72b436b9497c46", paths: ["/test/mjsunit/"], prepare: v8Prepare },
  webkit: { url: "https://github.com/WebKit/WebKit.git", commit: "b8840e1d645c1ebef72825ed63d58d176faf9951", paths: ["/JSTests/stress/"], prepare: webkitPrepare },
  gecko: { url: "https://github.com/mozilla-firefox/firefox.git", commit: "58d2c916b7bc1944b9cf34f0d74ce909fbe73e65", paths: ["/js/src/jit-test/lib/", "/js/src/jit-test/tests/", "/js/src/tests/non262/shell.js", "/js/src/tests/shell.js"], prepare: geckoPrepare },
};
