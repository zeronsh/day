const wide = '\u3000'.repeat(40), narrow = ' '.repeat(40);
console.log(/(\s{1,3})+a/.test(wide), /(?:\s{1,3})+(?<=a)/.test(narrow));
for (const text of [wide, narrow, '1'.repeat(40), 'b'.repeat(40), '\ude00'.repeat(40)]) {
  console.log([/(?<n>\s{1,3})+(?<=[^\s])/u, /(?:b[^a]*?)*[\s\d]/, /(?:[\udc00-\udfff][^\u0101]*?)*[\s\d]/, /^(\w+\s?)*$/, /(x+x+)+y/, /(?:.|1)*?c/su].map((r) => r.exec(text)?.[0].length).join(' '));
}
