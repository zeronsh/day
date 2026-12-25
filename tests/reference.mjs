import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import vm from "node:vm";

const HERE = fileURLToPath(import.meta.url), other = process.env.DAY_REFERENCE;

if (process.argv[1] === HERE) {
  const file = resolve(process.argv[2]);
  globalThis.print = (...x) => console.log("%s", x.map(String).join(" "));
  if (file.endsWith(".mjs")) await import(pathToFileURL(file));
  else vm.runInThisContext(readFileSync(file, "utf8"), { filename: file });
} else if (other && !existsSync(other)) {
  console.error(`missing ${other}, the program DAY_REFERENCE names`);
  process.exit(2);
}

export const NODE_DECIDES = !other;
export const REFERENCE = other ? [resolve(other)] : [process.execPath, "--stack-size=3900", "--no-warnings", HERE];
export const seen = (text) => (NODE_DECIDES ? text.replace(/\b(\w*Error): .*/g, "$1") : text);
