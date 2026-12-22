const pako = require("pako/dist/pako.js");
const text = require("text:three/build/three.core.js");

module.exports = function () {
  const sum = (a) => { let h = 2166136261; for (let i = 0; i < a.length; i++) h = Math.imul(h ^ a[i], 16777619); return a.length + ":" + (h >>> 0).toString(16); };
  const pixels = new Uint8Array(1 << 20);
  for (let i = 0; i < pixels.length; i++) pixels[i] = ((i >> 10) * 3 + (i & 1023) * 5 + ((i * 7919) >> 13 & 3)) >> 3;
  const z = pako.gzip(text), p = pako.deflate(pixels, { level: 3 });
  show("sizes", [sum(z), sum(p)]);
  for (let i = 0; i < 4; i++) show("text", pako.ungzip(z, { to: "string" }) === text);
  for (let i = 0; i < 4; i++) show("pixels", sum(pako.inflate(p)));
};
