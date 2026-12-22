function main() {
  let text = "";
  for (let i = 0; i < 4000; i++) text += String.fromCharCode(32 + ((i * 31) % 95));
  let hash = 0;
  for (let round = 0; round < 650; round++) {
    for (let i = 0; i < text.length; i++) hash = (Math.imul(hash, 31) + text.charCodeAt(i)) | 0;
  }
  let vowels = 0;
  for (let round = 0; round < 270; round++) {
    for (let i = 0; i < text.length; i++) {
      const c = text[i];
      if (c === "a" || c === "e" || c === "i" || c === "o" || c === "u") vowels++;
    }
    for (const c of text) if (c >= "0" && c <= "9") vowels++;
  }
  return hash + vowels;
}

const expected = -1854312180;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
