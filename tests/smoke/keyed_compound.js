const log = [];
const key = { toString() { log.push("key"); return "1"; } };
const array = [1, 2, 3], bytes = new Uint8Array(4), record = { 1: 10 };
function read(t, k) { t[k]; return typeof k; }
for (let i = 0; i < 4; i++) { read(bytes, 0); read(array, 0); }
console.log(read(record, key), read(bytes, key), log.splice(0).length);
function add(t, k) { t[k] += 5; return typeof k; }
function bump(t, k) { return [t[k]++, ++t[k], typeof k]; }
function fallback(t, k) { t[k] ??= 7; t[k] ||= 8; t[k] &&= 9; return t[k]; }
for (const t of [array, bytes, record, array, bytes]) { console.log(add(t, key), log.splice(0).length); console.log(bump(t, key).join(), log.splice(0).length); }
console.log(array.join(), bytes.join(), record[1], fallback({}, key), log.splice(0).length);
function nested(t, a, b) { t[a] += t[b] += 1; return t; }
console.log(JSON.stringify(nested({ x: 1, 1: 5 }, key, { toString() { log.push("inner"); return "x"; } })), log.join());
for (const f of [() => { null[key] += log.push("rhs"); }, () => { undefined[key]++; }]) try { log.length = 0; f(); } catch (e) { console.log(e.name, log.length); }
(function () { "use strict"; try { undeclared = (globalThis.undeclared = 5); } catch (e) { console.log(e.name, e.message, undeclared); } undeclared = 6; console.log(undeclared); })();
