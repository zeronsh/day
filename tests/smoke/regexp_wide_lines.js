const spaces = [0x1680, 0x2005, 0x2028, 0x2029, 0x202f, 0x3000, 0xfeff];
let wrong = 0;
function found(pattern, flags, text, at) {
  const match = new RegExp(pattern, flags).exec(text);
  if ((match ? match.index : -1) === at) return;
  wrong++;
  console.log(pattern, flags, escape(text), match && match.index, at);
}
for (const code of spaces) {
  const space = String.fromCharCode(code);
  for (const rest of ['b c d', 'b' + ' c'.repeat(20)]) {
    found('(?<=\\s)', '', 'a' + space + rest, 2);
    found('(?<=[\\s\\d])b', 'm', 'a' + space + rest, 2);
    found('(?<=\\n|\\s)', 's', '\u0436' + space + rest, 2);
    found('(?<=\\s)c', 'iu', 'a' + space + rest, 4);
  }
}
const face = '\u{1f600}';
found('(?<=[^a])', 'u', 'a' + face + 'b c d e f g h i j k', 3);
found('(?<=[^a])', 'u', face + 'b c d e f g h i j k', 2);
found('(?<=[^a])', '', face + 'b c d e f g h i j k', 1);
found('^', 'm', face + '\n\u2028b', 0);
found('^b', 'm', face + '\u2028b c d e f g h i j k', 3);
console.log(('a\u2028b c\u3000d' + face + ' e').split(/(?<=\s)/).map(escape).join('|'));
console.log('wrong', wrong);
