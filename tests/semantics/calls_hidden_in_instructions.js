const deep = (n) => n === 0 ? [n] : [n, ...deep(n - 1)];
const failed = (f) => { try { return f(); } catch (e) { return `${e.name}: ${e.message}`; } };

function looks(first, second, third) {
  const asked = [];
  const near = [first, second, third].map((x) => ({ x }));
  const scope = new Proxy({ held: 1 }, {
    has(target, key) {
      asked.push([String(key), deep(5).length]);
      if (key === "broken") throw new RangeError("asked for broken");
      return key in target;
    },
    get(target, key) { deep(4); return target[key]; },
  });
  const found = [];
  with (scope) {
    found.push(held + first);
    held = 7;
    found.push(typeof missing, held + second);
    found.push(failed(() => broken));
    try { broken; } catch (e) { found.push(e.message, near[2].x + third); }
  }
  return [found.join(), asked.every(([, n]) => n === 6), near.map((o) => o.x).join()].join(" ");
}
for (let i = 0; i < 3; i++) print(looks(i, i + 1, i + 2));

const tail = "-".repeat(3000);
function chosen(left) {
  const kept = [{ left }, { right: [left] }];
  let said = "";
  for (let i = 0; i < 12; i++) {
    const fresh = { i, list: [i, i + 1] };
    switch (i % 2 ? left + i : left + i + tail) {
      case "a1": said += "one"; break;
      case "a3": said += "three"; break;
      case "a5": said += "five"; break;
      case "a7": said += "seven"; break;
      case "a9": said += "nine"; break;
      case "a11": said += "eleven"; break;
      case "a13": said += "thirteen"; break;
      case "a15": said += "fifteen"; break;
      case "a17": said += "seventeen"; break;
      default: said += fresh.list[1] - fresh.i + fresh.i;
    }
  }
  return `${said} ${kept[0].left}${kept[1].right}`;
}
print(chosen("a"), chosen("b"));

async function* numbers(n) { for (let i = 0; i < n; i++) { const got = yield { i, list: deep(3) }; if (got) i += got.step; } }
function asks(rounds) {
  const near = [{ a: 1 }, { b: 2 }], all = [], from = numbers(rounds);
  for (let i = 0; i < rounds; i++) {
    const fresh = { i, list: [i, i + 1] };
    all.push(numbers(2).next(), from.next());
    near[0].a += fresh.list[1] - fresh.i;
  }
  return [all, near];
}
(async () => {
  const near = [{ a: 1 }, { b: 2 }];
  const all = numbers(20);
  let sum = 0;
  for (let i = 0; i < 8; i++) {
    const { value, done } = await all.next({ step: i % 2 });
    sum += done ? 100 : value.i * value.list.length;
  }
  const waiting = [all.next(), all.next({ step: 1 }), all.next()];
  const got = (await Promise.all(waiting)).map((x) => x.value.i);
  print(sum, got.join(), near[0].a + near[1].b);
  const [asked, kept] = asks(10);
  print((await Promise.all(asked)).reduce((sum, { value }) => sum + value.i, 0), kept[0].a, kept[1].b);
})();
