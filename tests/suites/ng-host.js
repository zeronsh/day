globalThis.$262 = {
  global: globalThis,
  gc: std.gc,
  evalScript: (source) => std.evalScript(source),
  detachArrayBuffer(buffer) { ArrayBuffer.prototype.transfer.call(buffer); return null; },
  drainJobs() { throw new Error("no drainJobs"); },
};
globalThis.setTimeout ??= os.setTimeout;
delete globalThis.std;
delete globalThis.os;
delete globalThis.bjson;
