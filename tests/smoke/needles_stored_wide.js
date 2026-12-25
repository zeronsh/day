const letters = "abcdefghijklmnopqrstuvwxyz0123456789";
let wrong = 0, seen = 0;
for (const around of [0, 1, 20, 70, 300, 5000]) for (const times of [1, 2, 3, 10, 40]) {
  const plain = letters.repeat(times), needle = ("ж" + plain + "ж").slice(1, -1), pad = "Z".repeat(around);
  let rope = pad + plain;
  rope += pad;
  for (const text of [pad + plain + pad, rope, (pad + plain + pad + "ж").slice(0, -1), ("é" + pad + plain + pad).slice(1)]) {
    const answers = [text.replace(needle, "Q"), text.replaceAll(needle, "Q"), text.replace(needle, () => "Q"), text.split(needle).join("Q"), text.replace(needle, "$`Q").slice(around)];
    if (around) answers.push([...text.slice(0, around)].join("") + "Q" + text.slice(text.lastIndexOf(needle) + needle.length));
    for (const answer of answers) { seen++; if (answer !== pad + (answer.length > around * 2 + 1 ? pad : "") + "Q" + pad && answer !== pad + "Q" + pad) wrong++; }
    seen++;
    if (text.indexOf(needle) !== around || !text.includes(needle) || !text.slice(around).startsWith(needle) || text.search(needle) !== around || text.match(needle).index !== around) wrong++;
  }
}
print(seen, wrong);
const digits = ("ж" + "1".repeat(70)).slice(1), key = ("ж" + letters + letters).slice(1), same = letters + letters;
print(Number(digits), BigInt(digits), parseInt(digits, 2), parseFloat(digits), key === same, { [same]: 1 }[key], new Map([[key, 2]]).get(same), new Set([same]).has(key), [same].indexOf(key), JSON.parse('"' + key + '"') === same, (0, eval)("'" + key + "'") === same, new RegExp(key).test(same), Symbol.for(key) === Symbol.for(same), key < same, key.localeCompare(same));
