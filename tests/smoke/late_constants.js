const seen = [];
const tried = (f) => { try { return f(); } catch (e) { return e.name; } };
const note = (...x) => seen.push(x.map(String).join(" "));

note("early", tried(size), tried(both), tried(inner), tried(reads), tried(kind));
const SIZE = 64;
note("after", size(), tried(both), inner(), reads(), kind());
const NAME = "wide", HALF = SIZE / 2, NEG = -SIZE, OFF = false, NIL = null, NONE = undefined, BIG = 12n, TINY = -0;
note("both", both(), inner(), HALF, NEG, OFF, NIL, NONE, BIG, 1 / TINY);

function size() { return SIZE + 1; }
function both() { return SIZE * 2 + NAME.length; }
function inner() { const add = (x) => x + SIZE; class A { b = SIZE; static c = SIZE + 1; get d() { return SIZE + 2; } } return [add(1), new A().b, A.c, new A().d].join(); }
function reads() { return typeof SIZE + typeof NAME2; }
function kind() { switch (64) { case SIZE: return "same"; default: return "other"; } }
var NAME2;

function first() { return typeof LATE; }
function second() { return LATE; }
function writes() { LATE = 5; }
note("typeof", tried(first), tried(second), tried(writes));
const LATE = 1.5;
note("typeof", tried(first), tried(second), tried(writes), LATE);

function* counts() { yield STEP; yield STEP * 2; return STEP * 3; }
const running = counts();
note("generator", tried(() => running.next().value), JSON.stringify(running.next()));
const waits = counts();
const STEP = 7;
note("generator", [...counts()], JSON.stringify(waits.next()), JSON.stringify(waits.next()), JSON.stringify(waits.next()));

async function later() { const a = typeof SOON; await null; return a + SOON; }
const soon = [];
later().then((x) => soon.push(x), (e) => soon.push(e.name));
const SOON = 11;
later().then((x) => soon.push(x), (e) => soon.push(e.name));

try { (() => { throw new Error("stop"); })(); } catch (e) { note(e.message); }
note("eval", tried(() => eval("LIMIT")), tried(evals));
const LIMIT = 9;
function evals() { return eval("LIMIT + 1"); }
note("eval", eval("LIMIT"), evals());
note("shadow", eval("var q = LIMIT; { const LIMIT = 3; q + LIMIT }"), (() => { const LIMIT = 4; return () => LIMIT; })()(), ((LIMIT) => LIMIT)(5));
function shadowed(LIMIT) { return LIMIT; }
function shadowing() { var LIMIT = 6; return () => LIMIT; }
function blocks() { const out = [LIMIT]; { const LIMIT = 2; out.push(LIMIT, (() => LIMIT)()); } for (const LIMIT of [1, 2]) out.push(LIMIT); try { throw 3; } catch (LIMIT) { out.push(LIMIT); } return out; }
note(shadowed(1), shadowing()(), blocks());

const loops = [];
for (let i = 0; i < 3; i++) { const each = i * 2; loops.push(() => each + LIMIT); }
note("loop", loops.map((f) => f()));
function make(n) { const each = n; return () => each * LIMIT; }
note("made", make(1)(), make(2)(), make("3")());

label: { if (seen.length) break label; }
for (const k of ["a", "b"]) note("top", k, LIMIT, LIMIT + 1, `${LIMIT}`, -LIMIT, LIMIT === 9, LIMIT > 9 ? 1 : 2);
note(tried(() => { LIMIT = 3; }), tried(() => { LIMIT++; }), tried(() => { [LIMIT] = [1]; }), tried(() => { for (LIMIT of [1]); }), LIMIT);

const { TAKEN, rest = SIZE } = { TAKEN: 3 }, [LISTED] = [4];
function taken() { return [TAKEN, rest, LISTED]; }
note(taken());
const objects = { SIZE, [NAME]: LIMIT }, words = [NAME, NAME + 1, NAME.length, NAME[0], objects[NAME]];
function named() { return [objects[NAME], objects.SIZE, NAME === "wide", { [NAME]: 1 }[NAME], NAME in objects]; }
note(words, named());
const accent = "gr\u00fc\u00dfe \ud83d\ude00", long = "x".repeat(100), joined = NAME + accent;
function texts() { return [accent, accent.length, long.length, joined, `${accent}!`]; }
note(texts());
const symbol = Symbol("s"), list = [1], nan = NaN, huge = 2 ** 60, deep = 1e21, sum = Math.max(3, 4);
function kinds() { return [typeof symbol, list, nan, huge, deep, sum, typeof BIG, BIG + 1n, NIL, NONE, OFF, OFF || 5, NIL ?? 6, 1 / TINY].map(String); }
note(kinds());
list.push(2);
note(kinds()[1]);

class Shape { side = SIZE; area() { return this.side * SIZE; } static of() { return new Shape(); } }
note(Shape.of().area());
class Early { static read() { return AFTER; } value() { return AFTER; } }
note(tried(Early.read), tried(() => new Early().value()));
const AFTER = "now";
note(Early.read(), new Early().value());

function once() { return tried(() => TWICE) + tried(() => TWICE); }
note(once());
const TWICE = 2;
note(once());

function recursive(n) { return n ? recursive(n - 1) + DEPTH : DEPTH; }
note(tried(() => recursive(2)));
const DEPTH = 5;
note(recursive(3));
[3, 1, 2].sort((a, b) => (a - b) * DEPTH).forEach((x) => note(x * DEPTH));
setTimeout(() => { console.log(seen.join("\n")); console.log(soon.join()); }, 0);
