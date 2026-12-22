import { readFileSync, writeSync } from "node:fs";
import vm from "node:vm";

const { Buffer } = globalThis;
globalThis.print = (s) => {
  for (let b = Buffer.from(s + "\n"); b.length;) try { b = b.subarray(writeSync(1, b)); } catch (e) { if (e.code !== "EAGAIN") throw e; }
};
process.on("unhandledRejection", () => {});
vm.runInThisContext(readFileSync(process.argv[2], "utf8"), { filename: process.argv[2] });
