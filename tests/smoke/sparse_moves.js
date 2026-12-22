let seed = 4242; const rnd = (n) => (seed = (seed * 1103515245 + 12345) & 0x7fffffff, (seed >> 8) % n);
const log = [];
function make() {
  const len = 5 + rnd(60), a = rnd(3) ? new Array(len) : { length: len };
  for (let n = rnd(12); n--;) a[rnd(len)] = rnd(100);
  for (let n = 1 + rnd(3); n--;) { const i = rnd(len); let v = i; try { Object.defineProperty(a, i, { get() { log.push("g" + i); if (rnd(6) == 0) a[rnd(len)] = 1; if (rnd(9) == 0) delete a[rnd(len)]; return v; }, set(x) { log.push("s" + i + "=" + x); v = x; }, enumerable: true, configurable: rnd(8) > 0 }); } catch (e) { } }
  if (rnd(6) == 0) try { Object.defineProperty(a, rnd(len), { value: "ro", writable: false, enumerable: true, configurable: rnd(2) > 0 }); } catch (e) { }
  if (rnd(12) == 0) Object.freeze(a); else if (rnd(12) == 0) Object.preventExtensions(a);
  return a;
}
const A = Array.prototype;
for (let t = 0; t < 300; t++) {
  const a = make(); log.length = 0; let r;
  if (rnd(40) == 0) Object.prototype[rnd(30)] = "P"; 
  try {
    switch (rnd(6)) {
      case 0: r = A.shift.call(a); break;
      case 1: r = A.unshift.call(a, ...Array(rnd(4)).fill("u")); break;
      case 2: r = A.splice.call(a, rnd(a.length), rnd(6), ...Array(rnd(6)).fill("i")); break;
      case 3: r = A.reverse.call(a) === a; break;
      case 4: r = A.copyWithin.call(a, rnd(a.length), rnd(a.length), rnd(a.length)) === a; break;
      case 5: r = A.splice.call(a, rnd(a.length), rnd(20)); break;
    }
  } catch (e) { r = e.name; }
  for (const k of Object.keys(Object.prototype)) delete Object.prototype[k];
  const d = Object.getOwnPropertyDescriptors(a);
  console.log(t, String(JSON.stringify(r)), log.join(), Object.keys(d).map((k) => k + ":" + ("value" in d[k] ? d[k].value : "acc") + +d[k].configurable).join());
}
