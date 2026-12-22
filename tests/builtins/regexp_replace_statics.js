const seen = [];
const t = (s, r, extra) => { seen.length = 0; s.replace(r, (m) => { seen.push(RegExp.lastMatch + "|" + RegExp.leftContext + "|" + RegExp.$1); extra?.(m); return ""; }); console.log(seen.join(" "), "/", RegExp.lastMatch, RegExp.rightContext); };
t("a1b2c3", /(\w)\d/g); t("a1b2c3", /(\w)\d/); t("aaab", /(a)/gy); t("ab\u{1F600}c", /(?:)/gu); t("a1b2c3", /(\w)\d/g, () => /z(y)/.exec("xzyx"));
t("none", /q/g); console.log("abcabc".replace(/b/g, "x"), RegExp.leftContext);
console.log("abcabc".replaceAll(/b(c)/g, () => RegExp.$1 + RegExp.leftContext));
const deep = (n) => "(".repeat(n) + "x" + ")".repeat(n);
const fall = (n) => { try { return fall(n + 1); } catch { try { return new RegExp(deep(900)).test("x"); } catch (e) { return e.constructor === SyntaxError || e.constructor === RangeError; } } };
console.log(fall(0), new RegExp(deep(900)).test("x"));
