for (const T of [Uint8Array, Int16Array, Float64Array, BigInt64Array]) {
  const one = T === BigInt64Array ? 1n : 1;
  for (const size of [128, 4096, 65536]) {
    const buffer = new ArrayBuffer(8 * T.BYTES_PER_ELEMENT, { maxByteLength: 65536 });
    const source = new T(buffer).fill(one);
    const guard = [];
    class Target extends T {
      constructor(n) {
        super(n);
        buffer.resize(size);
        for (let i = 0; i < 50; i++) guard.push(new T(n).fill(one));
      }
    }
    const made = Target.from(source);
    console.log(T.name, size, made.length, made.join(), source.length, guard.every((g) => g.every((v) => v === one)));
  }
}
const shared = new Uint8Array([1, 2, 3, 4]);
function same() { return shared; }
Object.setPrototypeOf(same, Uint8Array);
console.log(Uint8Array.from.call(same, shared) === shared, shared.join());
class Doubled extends Uint16Array { constructor(n) { super(n * 2); } }
console.log(Doubled.from(shared).join(), Uint16Array.from(shared).join());
