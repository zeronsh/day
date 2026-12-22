import { readFileSync } from "node:fs";

const read = (name) => JSON.parse(readFileSync(new URL(name, import.meta.url), "utf8"));
const pins = read("pins.json");
export const { date, dependencies: deps } = read("deps.json");

const harness = (name, setup) => new Function("file", `this.load("${setup}"); var c = this; this.it(file, function () { c.load(file); var r = globalThis.${name}.result; if (r) { for (var i = 0; i < r[1]; i++) c.note(true); if (r[0] !== r[1]) throw new Error((r[1] - r[0]) + " assertions failed"); } });`);

const compressTransform = (t, p) => {
  if (/\/test\/sandbox\.js$/.test(p)) return `function show(v) { return typeof v === "string" ? v : typeof v === "function" ? "[Function: " + v.name + "]" : v && typeof v === "object" && !(v instanceof Error) ? JSON.stringify(v) : String(v); }
    function run_code(code, prepend) { var text = "", log = function () { text += Array.prototype.map.call(arguments, show).join(" ") + "\\n"; }; try { new Function("console", "module", "exports", "require", "process", (typeof prepend === "string" ? prepend : "") + ";" + code)({ log: log, error: log, warn: log, info: log }, { exports: {} }, {}, require, { argv: [], env: {}, version: "v24.0.0", on: function () {}, exit: function () {}, stdout: { write: function (s) { text += s; } } }); return text; } catch (e) { return e; } }
    function same_stdout(a, b) { require("host").digest(typeof b === "string" ? b : "error " + (b && b.name)); if (typeof a !== typeof b) return false; return typeof a === "string" ? a === b : a.name === b.name; }
    module.exports = { run_code, same_stdout, has_toplevel: function (o) { return o.toplevel || (o.mangle && o.mangle.toplevel) || (o.compress && o.compress.toplevel); }, is_error: function (r) { return typeof r === "object"; }, patch_module_statements: function (c) { return c; } };`;
  if (!/\/test\/compress\.js$/.test(p)) return t;
  const pick = 'files = files.filter(function (f, i) { var s = require("host").shard; return i % s[1] === s[0]; });';
  if (p.startsWith("/terser")) return t.replace(/try_run_compress_tests_in_parallel\(\)\.catch[\s\S]*?\n\}\);/, 'require("host").it("driver", () => run_compress_tests(null, true));').replace("    async function test_file(file) {", `    ${pick}\n    async function test_file(file) {`)
    .replace("if (!await test_case(tests[i])) {", 'last_log = ""; const good = await Promise.resolve(tests[i]).then(test_case).catch((e) => { last_log = e.name + ": " + e.message; return false; }); require("host").digest(last_log); require("host").result(file + " " + i, good, last_log); if (!good) {').replace('console.log("%s", txt);', "last_log = txt;").replace("const already_logged", 'var last_log = "";\nconst already_logged');
  return t.replace(/\nvar batch = 50;[\s\S]*?\n\}\n(?=\nfunction evaluate)/, `\nvar last_log = "", minify_options = require("./ufuzz/options.json").map(JSON.stringify);\nvar dir = path.resolve(path.dirname(module.filename), "compress");\nrequire("host").it("driver", function () { var files = fs.readdirSync(dir).filter(function (n) { return /\\.js$/i.test(n); }); ${pick} files.forEach(function (file) { var tests = parse_test(path.resolve(dir, file)); Object.keys(tests).forEach(function (k) { last_log = ""; var good; try { good = test_case(tests[k]); } catch (e) { good = false; last_log = e.name + ": " + e.message; } require("host").digest(last_log); require("host").result(file + " " + k, good !== false, last_log); }); }); });\n`).replace('console.log("%s", tmpl.apply(null, arguments));', "last_log = tmpl.apply(null, arguments);");
};

const useChai = (c) => { var chai = c.require("chai"); c.define("expect", chai.expect); c.define("assert", chai.assert); };

function babelFixture(file) {
  var c = this, fs = this.fs(), top = "/babel/packages/babel-parser/test/fixtures", dir = file.slice(0, file.lastIndexOf("/")), chain = [], options = {};
  for (var at = dir; at.length > top.length; at = at.slice(0, at.lastIndexOf("/"))) chain.unshift(at);
  chain.forEach(function (d) { if (fs.existsSync(d + "/options.json")) options = Object.assign({}, options, JSON.parse(fs.readFileSync(d + "/options.json", "utf8"))); });
  var throws = options.throws;
  delete options.throws;
  if (/\.mjs$/.test(file)) options.sourceType = "module";
  this.it(dir.slice(top.length + 1), function () {
    var ast;
    try { ast = c.require("@babel/parser").parse(fs.readFileSync(file, "utf8"), Object.assign({ createParenthesizedExpressions: false, errorRecovery: true }, options)); }
    catch (e) { c.digest(e.message); if (throws === undefined) throw e; return; }
    c.note(true);
    c.digest(ast);
  });
}

function coffeeSetup(c) {
  var a = c.require("assert"), helpers = {};
  Object.keys(a).forEach(function (k) { c.define(k, a[k]); });
  c.define("require", c.require);
  c.define("CoffeeScript", c.require("./lib/coffeescript/index.js"));
  ["bold", "red", "green", "yellow", "reset"].forEach(function (k) { c.define(k, ""); });
  new Function("exports", CoffeeScript.compile(c.fs().readFileSync("test/support/helpers.coffee", "utf8"), { bare: true }))(helpers);
  Object.keys(helpers).forEach(function (k) { c.define(k, helpers[k]); });
}

function coffeeFile(file) {
  var js = CoffeeScript.compile(this.fs().readFileSync(file, "utf8"), { bare: true, filename: file, literate: /lit/.test(file) });
  this.it(file + " compiles", function () { this.digest(js); }.bind(this));
  new Function("require", "module", "exports", "__filename", "__dirname", js).call(globalThis, this.require, { exports: {} }, {}, file, "/coffeescript/test");
}

function ajvSetup(c) {
  var fs = c.fs(), paths = { draft6: "JSON-Schema-Test-Suite/tests/draft6", draft7: "JSON-Schema-Test-Suite/tests/draft7", draft2019: "JSON-Schema-Test-Suite/tests/draft2019-09", draft2020: "JSON-Schema-Test-Suite/tests/draft2020-12", tests: "tests", security: "security", extras: "extras", async: "async" };
  Object.keys(paths).forEach(function (k) {
    var files = fs.readdirSync("spec/" + paths[k], { recursive: true }).filter(function (f) { return /\.json$/.test(f); });
    fs.writeFileSync("spec/_json/" + k + ".js", "module.exports = [" + files.map(function (f) { return "{ name: " + JSON.stringify(f.replace(/\.json$/, "")) + ", test: require(" + JSON.stringify("../" + paths[k] + "/" + f) + ") }"; }).join(",\n") + "];");
  });
}

const vueGlobals = (c) => { ["DEV", "TEST", "ESM_BUNDLER", "CJS", "SSR", "COMPAT", "FEATURE_OPTIONS_API", "FEATURE_SUSPENSE"].forEach(function (k) { c.define("__" + k + "__", true); }); ["BROWSER", "GLOBAL", "ESM_BROWSER", "FEATURE_PROD_DEVTOOLS", "FEATURE_PROD_HYDRATION_MISMATCH_DETAILS"].forEach(function (k) { c.define("__" + k + "__", false); }); c.define("__VERSION__", "3.5.13"); c.load("/vue/scripts/setup-vitest.ts"); };

function esprimaSetup(c) {
  var fs = c.fs(), js = {}, json = {}, top = "test/fixtures";
  fs.readdirSync(top, { recursive: true }).forEach(function (f) { if (/\.js$/.test(f)) js[f.slice(0, -3)] = fs.readFileSync(top + "/" + f, "utf8"); else if (/\.json$/.test(f)) json[f.slice(0, -5)] = JSON.parse(fs.readFileSync(top + "/" + f, "utf8")); });
  fs.writeFileSync("test/dist/fixtures_js.js", "module.exports = " + JSON.stringify(js) + ";");
  fs.writeFileSync("test/dist/fixtures_json.js", "module.exports = " + JSON.stringify(json) + ";");
}

const list = {
  acorn: {
    tests: "test/run.js", alias: { "../acorn": "acorn/dist/acorn.js", "../acorn-loose": "acorn-loose/dist/acorn-loose.js" },
    transform: (t, p) => (p.endsWith("/run.js") ? t.replace("function report(state, code, message) {", 'function report(state, code, message) { var kind = name; require("host").it(kind + ": " + code, function () { if (state !== "ok") throw new Error(message); });') : t),
  },
  ajv: {
    tests: ["spec/*.spec.{ts,js}", "spec/{issues,options,async}/**/*.spec.ts"], shards: 4,
    modules: { "spec/JSON-Schema-Test-Suite": ["json-schema/JSON-Schema-Test-Suite", "e82bfdfa59c63cc74175d35fac81bb95e61db24b"], "spec/json-typedef-spec": ["jsontypedef/json-typedef-spec", "71ca275847318717c36f5a2322a8061070fe185d"] },
    alias: { "^(\\.\\.|\\./\\.\\.)$": "ajv", "^(\\.\\./)+dist/(.*)$": "ajv/dist/$2" }, prelude: ajvSetup,
  },
  async: { tests: "test/*.js", virtualDate: true, prelude: useChai },
  babel: { tests: "packages/babel-parser/test/fixtures/**/input.{js,ts,tsx,jsx,mjs,cts,mts}", shards: 4, each: babelFixture },
  "big-integer": { framework: "jasmine", tests: "spec/spec.js", limit: 110, prelude: (c) => { c.define("bigInt", c.require("./BigInteger.js")); } },
  "big.js": { tests: "test/methods/*.js", each: harness("test", "/big.js/test/test.js") },
  "bignumber.js": { tests: "test/methods/*.js", shards: 2, each: harness("Test", "/bignumber.js/test/tester.js") },
  bluebird: {
    known: { "long_stack_traces.js": "counts frames of the event loop of node", "Long stack traces with coroutines": "counts frames of the event loop of node", "Should not grow the stack": "counts frames of the event loop of node" },
    tests: "test/mocha/*.js", exclude: ["helpers"],
    prelude: (c) => {
      c.define("Promise", c.require("bluebird/js/release/bluebird.js"));
      c.define("adapter", Promise);
      Promise.defer = Promise.pending = function () { var r = {}; r.promise = new Promise(function (a, b) { r.resolve = r.fulfill = a; r.reject = b; }); return r; };
      Promise.config({ cancellation: true, longStackTraces: true });
    },
  },
  "bn.js": { tests: ["test/*-test.js", "test/pummel/*.js"], shards: 2, limit: 110 },
  chevrotain: { tests: "packages/chevrotain/test/**/*.ts", prelude: (c) => { c.require("chai").use(c.require("sinon-chai")); } },
  coffeescript: { tests: "test/*.{coffee,litcoffee}", exclude: ["import_assertions", "repl.coffee", "cluster"], prelude: coffeeSetup, each: coffeeFile },
  "core-js": { framework: "qunit", tests: "tests/unit-global/*.js", prelude: (c) => { c.require("core-js/full"); c.load("/core-js/tests/helpers/qunit-helpers.js"); } },
  csstree: { tests: "lib/__tests/*.js" },
  "d3-array": { tests: "test/**/*-test.js" },
  "d3-format": { tests: "test/**/*-test.js" },
  "d3-scale": { known: { "divergingLog.domain() handles a descending": "last digit of Math.log, glibc and fdlibm differ" }, tests: "test/**/*-test.js", tz: "America/Los_Angeles" },
  "date-fns": { framework: "jest", intl: true, tests: "src/**/test.ts", tz: ["UTC", "America/Sao_Paulo", "Asia/Kolkata"], shards: 3 },
  dayjs: { framework: "jest", intl: true, alias: { "^dayjs$": "/dayjs/src/index.js", "^dayjs/(.*)$": "/dayjs/src/$1" }, tests: ["test/*.test.js", "test/{plugin,locale,issues}/*.test.js"], tz: ["Pacific/Auckland", "Europe/London", "America/Whitehorse"] },
  "decimal.js": { tests: "test/modules/*.js", shards: 2, prelude: (c) => { c.define("total", 0); c.define("passed", 0); }, each: harness("T", "/decimal.js/test/setup.js") },
  diff: { tests: "test/**/*.js", alias: { "^(\\.\\./)+libesm/(.*)\\.js$": "/diff/src/$2" } },
  elliptic: { tests: "test/*-test.js", limit: 110 },
  escodegen: { tests: "test/*.js", exclude: ["identity.js"] },
  esprima: {
    tests: "test/unit-tests.js", prelude: esprimaSetup, alias: { "^(\\.\\./)+$": "esprima/dist/esprima.js" },
    transform: (t, p) => (p.endsWith("unit-tests.js") ? t.replace(/diff = require[^,]*,/, "").replace(/Object\.keys\(cases\)\.forEach[\s\S]*$/, "Object.keys(cases).forEach(function (k) { require('host').it(k, function () { evaluateTestCase(cases[k]); }); });") : t),
  },
  esquery: { tests: "tests/*.js", prelude: useChai },
  "fraction.js": { tests: "tests/*.js" },
  graphql: { tests: "src/**/__tests__/*-test.ts" },
  handlebars: {
    keepHooks: true, tests: "spec/*.js", modules: { "spec/mustache": ["mustache/spec", "83b0721610a4e11832e83df19c73ace3289972b9"] },
    alias: { "^(\\.\\./)+lib$": "handlebars/lib/index.js", "^(\\.\\./)+dist/(.*)$": "handlebars/dist/$2" }, prelude: (c) => { c.require("./spec/env/node.js"); },
  },
  "highlight.js": { tests: ["test/{api,parser,detect,markup,regex}/index.js"], alias: { "^(\\.\\./)+build$": "highlight.js/lib/index.js", "^(\\.\\./)+build/(.*)$": "highlight.js/$2" } },
  htmlparser2: { framework: "jest", tests: "src/**/*.spec.ts" },
  immer: { framework: "jest", tests: "__tests__/*.{js,ts,tsx}" },
  immutable: { framework: "jasmine", tests: "__tests__/*.ts", alias: { "^immutable$": "/deps/node_modules/immutable/dist/immutable.js" } },
  joi: { known: { "has a stack when enabled": "V8 infers names for functions assigned to properties" }, tests: "test/**/*.js", exclude: ["helper.js"], context: "flags" },
  "js-yaml": { tests: "test/**/*.js", exclude: ["support/", "samples-", "fuzzy"] },
  jsbi: { tests: "tests/{tests,as-int-n,dataview}.mjs", alias: { "^\\.\\./jsbi(\\.mjs)?$": "/jsbi/lib/jsbi.ts" } },
  lodash: {
    known: { "should return `false` if `Buffer` is not defined": "the test reads Function.caller, an extension Day leaves out" }, framework: "qunit", virtualDate: true, argv: ["lodash.js"], tests: "test/test.js", alias: { "../node_modules/lodash/lodash.js": "/deps/node_modules/lodash/lodash.js" }, transform: (t, p) => (p.endsWith("test/test.js") ? t.replace("QUnit.config.noglobals = true;\n    QUnit.load();\n    QUnit.start();", "") : t) },
  long: { tests: "tests/index.js", transform: (t, p) => (p.endsWith("tests/index.js") ? t.slice(0, t.indexOf("\n];") + 3) + "\ntests.forEach(function (f) { it(f.name, f); });" : t) },
  "lru-cache": { framework: "tap", tests: "test/*.ts", alias: { "^(\\.\\./)+(dist/(esm|commonjs)|src)/(.*)\\.js$": "/lru-cache/src/$4.ts", "^\\.\\./$": "/lru-cache/src/index.ts" } },
  luxon: { framework: "jest", intl: true, tests: "test/**/*.test.js", tz: "America/New_York" },
  "markdown-it": { tests: "test/*.mjs", exclude: ["pathological"] },
  marked: { framework: "none", tests: "test/unit/*.test.js", exclude: ["bin.test"], alias: { "../../lib/marked.esm.js": "marked/lib/marked.esm.js" } },
  mathjs: { counts: false, tests: "test/unit-tests/**/*.test.js", shards: 6 },
  micromatch: { tests: "test/*.js", alias: { picomatch: "picomatch2" } },
  minimatch: { framework: "tap", tests: "test/*.{js,ts}", alias: { "^\\.\\./(dist/(esm|commonjs)|src)/(.*)\\.js$": "/minimatch/src/$3.ts", "^\\.\\./(dist/commonjs/index)?$": "/minimatch/src/index.ts" } },
  mobx: { framework: "jest", decorators: true, prelude: (c) => { c.define("__DEV__", true); c.define("Event", function Event() {}); c.load("/mobx/packages/mobx/jest.setup.ts"); }, keepHooks: true, tests: "packages/mobx/__tests__/**/*.{js,ts,tsx}", exclude: ["utils/", "perf/", "/flow/", "perf."] },
  moment: { framework: "qunit", alias: { "^\\./locale/(.*)$": "/moment/src/locale/$1" }, tests: ["src/test/moment/*.js", "src/test/locale/*.js"], tz: ["Europe/Paris", "America/New_York"] },
  mustache: { tests: "test/*-test.js", modules: { "test/spec": ["mustache/spec", "72233f3ffda9e33915fd3022d0a9ebbcce265acd"] }, alias: { "../mustache": "/deps/node_modules/mustache/mustache.js" } },
  nearley: { framework: "jest", tests: "test/*.test.js" },
  "noble-ciphers": { tests: "test/*.test.js", skipTests: /unalign [1-7]|crosstest/, shards: 3, alias: { "^@noble/ciphers/(.*)$": "/noble-ciphers/src/$1.ts", "^\\.\\./([\\w-]+)(\\.js)?$": "/noble-ciphers/src/$1.ts" } },
  "noble-curves": { tests: "test/*.test.js", shards: 14, limit: 110, alias: { "^\\.\\./(esm/)?((abstract/)?[\\w-]+)(\\.js)?$": "/noble-curves/src/$2.ts" } },
  "noble-hashes": { tests: "test/*.test.js", exclude: ["slow-", "argon2", "eskdf", "async"], skipTests: /scrypt vector|clone.*big|cross-test|parallelhash|KeccakPRG/i, shards: 3, alias: { "^@noble/hashes/(.*)$": "/noble-hashes/src/$1.ts", "^\\.\\./([\\w-]+)(\\.js)?$": "/noble-hashes/src/$1.ts" } },
  nunjucks: { tests: "tests/*.js", exclude: ["browser", "util.js", "setup.js", "cli"] },
  pako: { tests: "test/*.js", exclude: ["helpers.js"] },
  parse5: {
    framework: "jest", tests: "packages/parse5/lib/**/*.test.ts",
    modules: { "test/data/html5lib-tests": ["html5lib/html5lib-tests", "a9f44960a9fedf265093d22b2aa3c7ca123727b9"], "test/data/html5lib-tests-fork": ["HTMLParseErrorWG/html5lib-tests", "11c3216c8ec790dbda1494a84f580e0ea41d55a1"] },
    alias: { "^parse5$": "/parse5/packages/parse5/lib/index.ts", "^parse5/dist/(.*)\\.js$": "/parse5/packages/parse5/lib/$1.ts", "^parse5-test-utils/(.*)\\.js$": "/parse5/test/$1.ts", "^parse5-htmlparser2-tree-adapter$": "/parse5/packages/parse5-htmlparser2-tree-adapter/lib/index.ts" },
  },
  parsimmon: { tests: "test/{core,laws,buffer}/*.js", prelude: (c) => { c.require("./test/setup.js"); } },
  peggy: { framework: "jest", tests: ["test/api/*.js", "test/behavior/*.js", "test/unit/**/*.js"] },
  pegjs: { framework: "jasmine", keepHooks: true, tests: ["spec/unit/**/*.js", "spec/api/*.js", "spec/behavior/*.js"], prelude: (c) => { c.define("peg", c.require("pegjs")); } },
  picomatch: { tests: "test/*.js" },
  postcss: { framework: "uvu", tests: "test/*.test.{js,ts}" },
  preact: { tests: ["test/shared/*.js", "test/node/*.js"], jsx: true, jsxFactory: "createElement", alias: { "^(\\.\\./)+$": "preact" } },
  "promises-tests": {
    tests: "lib/tests/*.js",
    prelude: (c) => { c.define("adapter", { deferred: function () { var d = {}; d.promise = new Promise(function (a, b) { d.resolve = a; d.reject = b; }); return d; }, resolved: function (v) { return Promise.resolve(v); }, rejected: function (v) { return Promise.reject(v); } }); },
  },
  q: { known: { "does not choke on rejection reasons with an undefined `stack`": "assigns undefined to Error.prototype.stack, which test262 wants to throw" }, framework: "jasmine", tests: "spec/{q-spec,queue-spec}.js" },
  qs: { framework: "tape", tests: "test/{parse,stringify,utils}.js" },
  ramda: { known: { "natural comparator function out of the identity": "localeCompare with the numeric option of Intl" }, tests: "test/*.js", exclude: ["test/examplesRunner"], alias: { "../source/index.js": "/ramda/source/index.js", "^\\.\\./source/internal/(.*)$": "ramda/src/internal/$1" } },
  recast: { tests: "test/*.ts", exclude: ["test/run"] },
  "regexpu-core": { tests: "tests/tests.js" },
  rxjs: {
    tests: "spec/**/*-spec.ts", exclude: ["/ajax/", "/websocket/"], sharedThis: true, keepHooks: true,
    alias: { "^rxjs$": "/rxjs/src/index.ts", "^rxjs/(\\w+)$": "/rxjs/src/$1/index.ts", "^rxjs/internal/(.*)$": "/rxjs/src/internal/$1" },
    prelude: (c) => {
      c.define("requestAnimationFrame", function (f) { return setTimeout(function () { f(performance.now()); }, 16); });
      c.define("cancelAnimationFrame", clearTimeout);
      c.require("./spec/helpers/setup.ts");
      c.require("chai").use(c.require("sinon-chai"));
    },
  },
  semver: { framework: "tap", tests: "test/{classes,functions,internal,ranges}/*.js" },
  "source-map": { tests: "test/test-*.js", transform: (t, p) => (/test-[\w-]+\.js$/.test(p) ? `${t}\nObject.keys(exports).forEach(function (k) { it(k, function () { return exports[k](require("assert")); }); });` : t) },
  "temporal-polyfill": { intl: true, tests: "test/{datemath,ecmascript}.mjs", alias: { "@js-temporal/polyfill": "/temporal-polyfill/lib/index.ts" } },
  terser: { tests: "test/compress.js", wide: true, shards: 4, limit: 110, transform: compressTransform },
  typebox: { tests: "test/runtime/**/*.ts", shards: 2, alias: { "^@sinclair/typebox$": "/typebox/src/index.ts", "^@sinclair/typebox/(\\w+)$": "/typebox/src/$1/index.ts" } },
  "uglify-js": { tests: "test/compress.js", wide: true, shards: 4, limit: 110, transform: compressTransform },
  underscore: {
    framework: "qunit", virtualDate: true, tests: "test/{arrays,chaining,collections,functions,objects,utility}.js", prelude: (c) => { c.define("_", c.require("./underscore-umd.js")); }, alias: { "../underscore-umd.js": "/underscore/underscore-umd.js" },
    transform: (t, p) => (p.endsWith("utility.js") ? t.replace(/if \(typeof require == 'function'\)(?= \{\s*QUnit\.test\('noConflict)/, "if (false)") : t),
  },
  validator: { tests: "test/{validators,sanitizers,exports,util}*.js", alias: { "^\\.\\./(validator\\.js|index)$": "validator" } },
  vue: {
    framework: "jest", vi: true, shards: 2, keepHooks: true, prelude: vueGlobals, tests: ["packages/{reactivity,shared,compiler-core,compiler-dom,compiler-sfc,compiler-ssr}/__tests__/**/*.spec.ts", "packages/runtime-core/__tests__/**/*.spec.{ts,tsx}"],
    alias: { "^@vue/([\\w-]+)$": "/vue/packages/$1/src/index.ts", "^vue$": "/vue/packages/vue/src/index.ts" },
  },
  xregexp: { framework: "jasmine", tests: "tests/spec/*.js", alias: { "../../xregexp-all": "xregexp/xregexp-all.js" }, prelude: (c) => { c.fs().readdirSync("tests/helpers").forEach(function (f) { c.require("./tests/helpers/" + f); }); } },
  yaml: {
    framework: "jest", tests: "tests/**/*.ts", exclude: ["_utils", "tests/json-test-suite/"], alias: { "^yaml$": "/yaml/src/index.ts", "^yaml/cli$": "/yaml/src/cli.ts", "^yaml/util$": "/yaml/src/util.ts" },
    modules: { "tests/yaml-test-suite": ["eemeli/yaml-test-suite", "50861920b1fd990159811fdbdca1beeb7ab3604a"], "tests/json-test-suite": ["nst/JSONTestSuite", "984defc2deaa653cb73cd29f4144a720ec9efe7c"] },
  },
  yup: { framework: "jest", tests: "test/*.ts", exclude: ["helpers.ts"] },
  zod: { framework: "jest", tests: "src/__tests__/*.test.ts" },
};

export const suites = Object.fromEntries(Object.entries(list).map(([name, suite]) => [name, { ...pins[name], ...suite }]));
