const pako = require("pako/dist/pako.js");

module.exports = function () {
  let seed = 7;
  const rnd = () => (seed = (Math.imul(seed, 1103515245) + 12345) >>> 0) >>> 16;
  const text = Array.from({ length: 12000 }, () => ["the", "quick", "brown", "fox", "jumps", "over", "déjà", "lazy", "dog", "😀"][rnd() % 10] + (rnd() % 9 ? " " : "\n")).join("");
  const noise = new Uint8Array(40000).map(() => rnd() & 255), flat = new Uint8Array(100000);
  const sum = (a) => { let h = 2166136261; for (const b of a) h = Math.imul(h ^ b, 16777619); return a.length + ":" + (h >>> 0).toString(16); };
  for (const level of [0, 1, 4, 6, 9]) {
    const z = pako.deflate(text, { level });
    show("level " + level, [sum(z), pako.inflate(z, { to: "string" }) === text, sum(pako.gzip(noise, { level })), sum(pako.deflateRaw(flat, { level }))]);
  }
  for (const strategy of [1, 2, 3, 4]) show("strategy " + strategy, sum(pako.deflate(text, { strategy, memLevel: 9, windowBits: 12 })));
  show("dictionary", sum(pako.inflate(pako.deflate("the quick brown fox", { dictionary: "quick brown" }), { dictionary: "quick brown" })));
  const d = new pako.Deflate({ level: 7, gzip: true, header: { name: "x.txt", time: 5 } });
  for (let i = 0; i < flat.length; i += 7001) d.push(noise.subarray(i % 30000, i % 30000 + 7001), i + 7001 >= flat.length);
  const i = new pako.Inflate();
  for (let at = 0; at < d.result.length; at += 999) i.push(d.result.subarray(at, at + 999));
  show("stream", [sum(d.result), i.err, sum(i.result), i.header.name]);
  const damaged = pako.deflate(noise);
  damaged[500] ^= 255;
  for (const bad of [damaged, new Uint8Array([1, 2, 3]), damaged.subarray(0, 50)]) try { show("bad", sum(pako.inflate(bad) ?? [])); } catch (e) { show("bad", String(e)); }
};
