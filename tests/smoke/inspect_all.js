class A { constructor(){ this.x=1; this['a b']=[1,2,[3,[4,[5,[6]]]]]; } get g(){return 1} static s = 5 }
class B extends Array {} class M2 extends Map {}
const o = { f(){}, a:()=>1, async b(){}, *c(){}, async *d(){}, A, n:null, u:undefined, s:'it\'s\n\x01"`', neg:-0, big:12n, sy:Symbol('q'), [Symbol('k')]:1, get z(){return 1}, set z(v){}, set w(v){}, get y(){return 2}};
console.log(o, new A, new B(1,2,3), new M2([[1,{a:1}],['x',[1]]]), new Set([1,'2',{}]));
o.self=o; console.log(o.self);
console.log([1,,3,,,,4], new Array(200000), Array.from({length:150},(_, i)=>i), new Uint8Array(120), new Float64Array([1.5,-0]));
console.log(Promise.resolve(4), Promise.reject(new Error('x')).catch(()=>{}) , new Promise(()=>{}), (()=>{const p=Promise.reject(3); p.catch(()=>{}); return p})());
console.log(new Date(0), /a\/b/gi, new Number(-0), new String('abc'), Object(Symbol('m')), Object(3n), new Boolean(false));
console.log(Object.create(null), Object.create({constructor:5}), Object.assign(Object.create(null),{a:1}), (function(){return arguments})(1,2), (function*(){})(), new Proxy({}, {}));
const e = new TypeError('bad\n'); e.extra = {a:1}; e.stack='TypeError: bad\n  at x\n\n'; console.log(e, [e], {e});
class E2 extends Error { get [Symbol.toStringTag]() { return 'Tag'; } } const e2=new E2('hi'); e2.stack=''; console.log(e2);
console.log({[Symbol.toStringTag]:'T', a:1}, new (class Foo { get [Symbol.toStringTag](){return 'Foo'} }), new (class Foo { get [Symbol.toStringTag](){return 'Fob'} }));
console.log('%s is %d and %i %f %j %o %O %c %% %x', 'é', 42.5, 42.9, '1.5', {a:[1]}, [1], {b:2}, 'css', 'rest', 1);
console.log('%s', {toString(){return 'own'}}, '100%', '%'); console.log('%'); console.log('%d', 5n, '%s'); console.log('a%', 1); console.log();
console.log(globalThis === undefined, Math, JSON, Reflect, new WeakMap, new ArrayBuffer(8), new DataView(new ArrayBuffer(4)), Symbol('é漢😀'), 'é漢😀\ud800');
console.log({'é':1, 'a-b':2, 1:3, _a:4, $:5}, ['é漢😀\ud800', "'", "'\"", "'\"`"], {a:{b:{c:{d:{}}}}}, [[[[[]]]]]);
console.log({l:'x'.repeat(100), m:'y'.repeat(20), n:{o:'z'.repeat(70)}}, Array.from({length:30},(_, i)=>'item'+i));
const f=function(){}; f.p=1; f.q={f}; console.log(f, class {}, class X { static a=1 }, Object.assign(()=>{}, {z:1}));
const big={}; for(let i=0;i<120;i++) big['k'+i]=i; console.log(big); console.log(new Map(Array.from({length:110},(_, i)=>[i,i])));
const t=new Uint8Array(3); t.foo=1; const ar=[1]; ar.foo=2; ar[Symbol('s')]=3; ar[-1]=4; console.log(t, ar);
try { null.foo } catch (x) { console.log(x.message) } try { o.nope.x } catch (x) { console.log(x.message) } try { (0, o.nope)(1) } catch (x) { console.log(x.message) } try { o.nope?.a.b(1); o.a().b.c() } catch (x) { console.log(x.message) }
try { new (class Q{ #p; static t(z){ z.#p } }).constructor.t({}) } catch (x) { console.log(x.message) } try { ({}) () } catch (x) { console.log(x.message) } try { [...{a:1}] } catch (x) { console.log(x.message) } try { new 5 } catch (x) { console.log(x.message) }
try { Symbol('x')() } catch (x) { console.log(x.message) } try { 'y'.repeat(300)() } catch (x) { console.log(x.message) } try { ('é'.repeat(300))(); } catch (x) { console.log(x.message) } try { 123456789012345678901234567890n() } catch (x) { console.log(x.message) }
try { undefined.x } catch (x) { console.log(x.stack.split("\n")[0]) }
