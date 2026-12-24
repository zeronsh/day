const P = console.log;
function T(name, f) { let log = []; const o = new Proxy({}, { get(t, k) { log.push(String(k)); return Reflect.get(t, k); } }); try { f(o); } catch (e) { log.push(e.constructor.name); } console.log(name, log.join()); }
for (const m of ['match', 'matchAll', 'replace', 'replaceAll', 'search', 'split', 'startsWith', 'includes', 'endsWith']) T(m, o => 'aXbXc'[m](o, 'q'));
T('RegExp', o => RegExp(o)); T('new RegExp', o => new RegExp(o)); T('exec', o => /b/.exec(o)); T('test', o => /b/.test(o)); T('m', o => /b/[Symbol.match](o)); T('re.match', o => RegExp.prototype[Symbol.match].call(o, 'a'));
const plain = /b/; plain[Symbol.match] = undefined; plain[Symbol.search] = undefined;
P('a/b/c'.match(plain), 'a/b/c'.search(plain), 'abc'.match('b').index, 'abc'.search('c'), 'abc'.match(undefined)[0] === '', [...'a.b.c'.matchAll('.')].length, 'null'.match(null)[0]);
try { 'a'.match('('); } catch (e) { P(e.name); }
try { 'a'.matchAll(Symbol()); } catch (e) { P(e.name); }
const keep = RegExp.prototype.exec; let ran = 0; RegExp.prototype.exec = function (s) { ran++; return keep.call(this, s); };
P('abc'.match('b')[0], ran); RegExp.prototype.exec = keep;
