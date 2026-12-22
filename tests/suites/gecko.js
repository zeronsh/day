var $skip = (why) => { throw `$skip ${why}`; };
var quit = (code = 0) => { throw `$quit ${code}`; };
var $noop = () => {};
var assertEq = (a, b, message) => {
  if (!Object.is(a, b)) {
    const show = (x) => { try { return typeof x === "string" ? JSON.stringify(x) : typeof x === "bigint" ? x + "n" : Object.is(x, -0) ? "-0" : String(x); } catch { return typeof x; } };
    throw new Error("Assertion failed: got " + show(a) + ", expected " + show(b) + (message ? ": " + message : ""));
  }
};
var actual = "", expected = "", appendToActual = (s) => { actual += s + ","; };
var libdir = "/lib/", scriptdir = "/tests/", scriptPath = "", scriptArgs = [];
var gc = () => { $262.gc(); return "before 1, after 1\n"; }, minorgc = gc, maybegc = gc;
for (const name of `gczeal unsetgczeal schedulegc selectforgc verifyprebarriers verifypostbarriers deterministicgc schedulezone abortgc fullcompartmentchecks
setJitCompilerOption gcPreserveCode relazifyFunctions trialInline backgroundTrialInline assertFloat32 assertRecoveredOnBailout bailout bailAfter invalidate
enableSingleStepProfiling disableSingleStepProfiling enableShellAllocationMetadataBuilder options ignoreUnhandledRejections clearKeptObjects assertJitStackInvariants
setTestFilenameValidationCallback setBufferStreams sleep pinArrayBufferOrViewLength enableLastWarning disableLastWarning clearLastWarning
dumpHeap validategc startTraceLogger stopTraceLogger forceLexicalInitializationByName disableTrackAllocations setSavedStacksRNGState dumpValue dumpObject dumpBacktrace
setPrefValue setIonCheckGraphCoherency clearSavedFrames`.split(/\s+/)) globalThis[name] = $noop;
var inIon = () => true, inJit = () => true, isLcovEnabled = () => false, currentgc = () => ({});
var gcparam = () => 0, getJitCompilerOptions = () => ({ "ion.warmup.trigger": 10, "baseline.warmup.trigger": 10 });
var largeArrayBufferSupported = () => false, helperThreadCount = () => 0, wasmIsSupported = () => false, isAsmJSCompilationAvailable = () => false;
var getBuildConfiguration = (name) => (name === undefined ? new Proxy({}, { get: () => false }) : name === "pointer-byte-size" ? 8 : false);
var getRealmConfiguration = () => new Proxy({}, { get: () => false }), getPrefValue = () => false;
var nurseryStringsEnabled = () => true, isNurseryAllocated = () => true, isInStencilCache = () => false;
var drainJobQueue = () => { $262.drainJobs(); };
var detachArrayBuffer = (b) => { $262.detachArrayBuffer(b); };
var evaluate = (source) => $262.evalScript(source);
var newRope = (a, b) => a + b, newString = (s) => s, newDependentString = (s, a, b) => s.substring(a, b), ensureLinearString = (s) => s, atomize = (s) => s;
var fromCodePoint = String.fromCodePoint, isProxy = () => $skip("isProxy"), printErr = print, putstr = print, dateNow = Date.now;
var immutablePrototypesEnabled = () => false;
var getMaxArgs = () => 500000, getLastWarning = () => null;
var assertThrowsInstanceOf = (f, ctor, message) => {
  try { f(); } catch (e) { if (e instanceof ctor) return; throw new Error(`Assertion failed: expected ${ctor.name}, got ${e}` + (message ? ": " + message : "")); }
  throw new Error(`Assertion failed: expected ${ctor.name}, no exception thrown` + (message ? ": " + message : ""));
};
