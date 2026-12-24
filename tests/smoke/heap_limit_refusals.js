const limited = typeof process === "undefined";
const fill = () => {
  const keep = [];
  try { while (limited) keep.push(new Array(300).fill(1.5)); } catch (e) {}
  for (let size = 1 << 18; size >= 1 << 13; size /= 2) try { keep.unshift(new ArrayBuffer(size)); } catch (e) {}
  return keep;
};

const stack = new DisposableStack();
let ran = 0, refused = !limited;
try { for (let i = 0; limited || i < 9; i++) stack.defer(() => { ran++; }); } catch (e) { refused = e instanceof RangeError; }
stack.dispose();
console.log("disposable", refused, ran > 0, stack.disposed);

const wide = {};
for (let i = 0; i < 30000; i++) wide["k" + i] = i;
for (let i = 0; i < 16000; i++) delete wide["k" + i];
let keep = fill();
try { wide.added = 1; } catch (e) {}
keep = null;
let wrong = 0;
for (let i = 0; i < 30000; i++) if (wide["k" + i] !== (i < 16000 ? undefined : i)) wrong++;
console.log("compacted", wrong);

const source = "[" + Array.from({ length: 12000 }, (_, i) => `"text${i}"`).join() + "]";
let evaluated = 0;
const nothing = [];
for (let round = 0; round < 6; round++) {
  keep = fill();
  keep.length -= Math.min(keep.length, 200 * round);
  let list = nothing;
  try { list = (0, eval)(source); } catch (e) {}
  keep = null;
  for (let i = 0; i < list.length; i++) if (list[i] !== "text" + i) wrong++;
  evaluated++;
}
console.log("evaluated", evaluated, wrong);
