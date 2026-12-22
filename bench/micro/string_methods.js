function main() {
  const line = "The quick brown fox jumps over the lazy dog, then naps; again and again";
  let n = 0;
  for (let i = 0; i < 105000; i++) {
    const words = line.split(" ");
    n += words.length;
    n += words.join("-").length;
    n += line.indexOf("lazy") + line.lastIndexOf("again");
    n += line.replace("fox", "cat").length + line.replaceAll("again", "x").length;
    n += line.toUpperCase().charCodeAt(4) + line.toLowerCase().charCodeAt(0);
    n += line.slice(4, 9).padStart(12, "*").length + "  trimmed ".trim().length;
    n += line.substring(10, 20).startsWith("brown") ? 1 : 0;
    n += line.includes("jumps") && !line.endsWith("nope") ? 1 : 0;
    n += "ab".repeat(8).length;
  }
  return n;
}

const expected = 58170000;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
