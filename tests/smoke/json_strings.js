let seed = 7;
const pick = n => ((seed = Math.imul(seed, 1103515245) + 12345 | 0) >>> 8) % n;
const plain = ["a", " ", "é", "ÿ", "中", "Ā", "\u{1F600}"];
const spelled = [["\\n", "\n"], ["\\\"", "\""], ["\\\\", "\\"], ["\\/", "/"], ["\\u00e9", "é"], ["\\u4E2d", "中"], ["\\ud83d", "\ud83d"]];
const same = (made, wanted, of) => {
  if (made !== wanted || made.length !== wanted.length) throw new Error(JSON.stringify([made, wanted, of]));
  for (let i = 0; i < wanted.length; i++) {
    if (made.charCodeAt(i) !== wanted.charCodeAt(i)) throw new Error("unit " + i + " of " + of);
  }
};
for (let round = 0; round < 12000; round++) {
  const letters = [1, 3, 4, 7][pick(4)];
  const each = [0, 2, 8, 30][pick(4)];
  const kinds = [4, 5, 7][pick(3)];
  const n = pick(4) ? pick(40) : pick(150);
  let source = "";
  let wanted = "";
  for (let i = 0; i < n; i++) {
    if (each && pick(each) === 0) {
      const [from, to] = spelled[pick(kinds)];
      source += from;
      wanted += to;
    } else {
      const c = pick(6) ? "x" : plain[pick(letters)];
      source += c;
      wanted += c;
    }
  }
  const beside = ["", "z", "ÿ", "中"][pick(4)];
  const text = `["${source}","${beside}","${source}"]`;
  const read = JSON.parse(text);
  same(read[0], wanted, text);
  same(read[1], beside, text);
  same(read[2], wanted, text);
  same(JSON.parse(`"${source}"`), wanted, text);
  same(JSON.parse(JSON.stringify([wanted]))[0], wanted, text);
  same(JSON.parse(`{"k${source}":1}`, (k, v) => v === 1 ? k : v)["k" + wanted], "k" + wanted, text);
  let failed = false;
  try { JSON.parse(`["${source}`); } catch (e) { failed = e instanceof SyntaxError; }
  if (!failed) throw new Error("no end: " + text);
}
console.log("ok");
