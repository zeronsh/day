const say = typeof print === 'function' ? print : console.log;
const kept = [];
let check = 0;
for (let i = 0; i < 6000; i++) {
  const size = i % 97 === 0 ? 300000 : 8 + i % 500 * 8;
  const buffer = new ArrayBuffer(size), words = new Uint32Array(buffer), bytes = new Uint8Array(buffer, 4, 4);
  words[0] = i; bytes[0] = i % 256; words[words.length - 1] = i * 2;
  if (i % 40 === 0) kept.push([i, words, bytes]);
  check += words[words.length - 1] % 7;
}
let wrong = 0;
for (const [i, words, bytes] of kept) if ((words.length > 2 && words[0] !== i) || bytes[0] !== (words.length > 2 ? i % 256 : (i * 2) % 256) || words[words.length - 1] !== i * 2) wrong++;
say('kept', kept.length, 'wrong', wrong, check);
const grown = new ArrayBuffer(16, { maxByteLength: 100000 }), seen = new Uint8Array(grown);
for (let i = 16; i < 100000; i += 333) { grown.resize(i); seen[i - 1] = i % 251; new Uint8Array(64); }
let sum = 0;
for (let i = 16; i < 100000; i += 333) sum += seen[i - 1] === i % 251 ? 1 : 0;
say('grown', sum, seen.length);
let moved = new ArrayBuffer(64); new Uint8Array(moved)[5] = 9;
for (let i = 0; i < 300; i++) moved = moved.transfer(64 + i * 8);
say('moved', new Uint8Array(moved)[5], moved.byteLength);
