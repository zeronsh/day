const check = (name, value) => print(name + " " + JSON.stringify(value));
check("bytes", String.fromCharCode.apply(null, new Uint8Array([72, 105, 0, 255])));
check("signed", String.fromCharCode.apply(null, new Int8Array([72, -1])).charCodeAt(1));
check("wide", String.fromCharCode.apply(null, new Uint16Array([0x65e5, 65])));
check("wrap", String.fromCharCode(65536 + 65, 65536 * 3 + 66));
check("wrap wide", String.fromCharCode(65536 + 0x65e5, -1).charCodeAt(1));
check("floats", String.fromCharCode.apply(null, new Float64Array([65.9, NaN, 66])));
check("mixed", String.fromCharCode("65", 66, { valueOf: () => 67 }, null));
check("none", String.fromCharCode() === "" && String.fromCharCode.apply(null, new Uint8Array(0)) === "");
check("equal", String.fromCharCode(97, 98) === "ab" && { ab: 1 }[String.fromCharCode(97, 98)]);
class Short extends Uint8Array { get length() { return 2; } }
class Long extends Uint8Array { get length() { return 4; } }
const count = (...list) => list.map(String).join();
check("short", count.apply(null, new Short([1, 2, 3])));
check("long", count.apply(null, new Long([1, 2, 3])));
check("big", count.apply(null, new BigInt64Array([1n, -2n])));
const shrinking = new Uint8Array(new ArrayBuffer(4, { maxByteLength: 8 }));
shrinking.buffer.resize(2);
check("resized", count.apply(null, shrinking));
check("reflect", Reflect.apply(Math.max, null, new Float32Array([1.5, 2.5])));
check("construct", Reflect.construct(Array, new Uint8Array([1, 2, 3])));
check("concat order", "a".concat({ toString() { print("first"); return "b"; } }, { toString() { print("second"); return "c"; } }, 1));
check("concat none", "a".concat());
for (const x of [0.1, 0.5, 1 / 3, 1 / 2048, 1 / 4096, 5e-324, 123.456, -0.75, 1 - 2 ** -53, 4503599627370495.5, 2 ** -11 * (1 + 2 ** -52)]) check("binary " + x, x.toString(2));
