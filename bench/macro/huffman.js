function frequencies(bytes) {
  const counts = new Array(256).fill(0);
  for (let i = 0; i < bytes.length; i++) counts[bytes[i]]++;
  return counts;
}

function buildTree(counts) {
  let nodes = [];
  counts.forEach((count, symbol) => {
    if (count > 0) nodes.push({ count, symbol, left: null, right: null });
  });
  while (nodes.length > 1) {
    nodes.sort((a, b) => b.count - a.count || b.symbol - a.symbol);
    const right = nodes.pop(), left = nodes.pop();
    nodes.push({ count: left.count + right.count, symbol: Math.min(left.symbol, right.symbol), left, right });
  }
  return nodes[0];
}

function assignCodes(node, bits, length, table) {
  if (node.left === null) {
    table[node.symbol] = { bits, length };
    return table;
  }
  assignCodes(node.left, bits << 1, length + 1, table);
  assignCodes(node.right, (bits << 1) | 1, length + 1, table);
  return table;
}

function encode(bytes, table) {
  const out = new Uint8Array(bytes.length * 2);
  let at = 0, buffer = 0, held = 0;
  for (let i = 0; i < bytes.length; i++) {
    const { bits, length } = table[bytes[i]];
    buffer = (buffer << length) | bits;
    held += length;
    while (held >= 8) {
      held -= 8;
      out[at++] = buffer >> held;
      buffer &= (1 << held) - 1;
    }
  }
  if (held > 0) out[at++] = buffer << (8 - held);
  return out.subarray(0, at);
}

function decode(packed, tree, size) {
  const out = new Uint8Array(size);
  let node = tree, at = 0;
  for (let i = 0; at < size; i++) {
    const byte = packed[i];
    for (let bit = 7; bit >= 0 && at < size; bit--) {
      node = (byte >> bit) & 1 ? node.right : node.left;
      if (node.left === null) {
        out[at++] = node.symbol;
        node = tree;
      }
    }
  }
  return out;
}

function adler(bytes) {
  let a = 1, b = 0;
  for (const v of bytes) {
    a = (a + v) % 65521;
    b = (b + a) % 65521;
  }
  return b * 65536 + a;
}

function main() {
  const text = "it was the best of times, it was the worst of times, it was the age of wisdom... ";
  const bytes = new Uint8Array(500000);
  for (let i = 0; i < bytes.length; i++) bytes[i] = text.charCodeAt((i + ((i / 997) | 0)) % text.length);
  const tree = buildTree(frequencies(bytes));
  const packed = encode(bytes, assignCodes(tree, 0, 0, {}));
  const back = decode(packed, tree, bytes.length);
  if (adler(back) !== adler(bytes)) throw new Error("round trip failed");
  return packed.length + ":" + adler(packed);
}

const expected = "228394:3305328276";
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
