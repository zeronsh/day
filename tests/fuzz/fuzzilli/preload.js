var $262 = {
  gc,
  global: globalThis,
  evalScript: (0, eval),
  detachArrayBuffer(buffer) { buffer.transfer(); },
  createRealm() { return $262; },
  agent: { start() {}, broadcast() {}, getReport() { return null; }, sleep() {}, monotonicNow() { return 0; } },
};
var $DONE = function (error) { if (error) throw error; };
