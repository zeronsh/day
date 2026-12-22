function escapeField(value) {
  const text = String(value);
  return /[",\n]/.test(text) ? '"' + text.replace(/"/g, '""') + '"' : text;
}

function write(rows) {
  let out = "";
  for (const row of rows) {
    for (let i = 0; i < row.length; i++) {
      if (i > 0) out += ",";
      out += escapeField(row[i]);
    }
    out += "\n";
  }
  return out;
}

function parse(text) {
  const rows = [];
  let row = [], field = "", quoted = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (quoted) {
      if (c !== '"') field += c;
      else if (text[i + 1] === '"') {
        field += '"';
        i++;
      } else quoted = false;
    } else if (c === '"') quoted = true;
    else if (c === ",") {
      row.push(field);
      field = "";
    } else if (c === "\n") {
      row.push(field);
      rows.push(row);
      row = [];
      field = "";
    } else field += c;
  }
  return rows;
}

function main() {
  const rows = [["id", "name", "amount", "note"]];
  for (let i = 0; i < 1500; i++) {
    rows.push([i, "customer " + (i % 97), (i * 3.75).toFixed(2), i % 5 === 0 ? 'said "hi", left' : "ok"]);
  }
  let check = 0;
  for (let round = 0; round < 28; round++) {
    const text = write(rows);
    const back = parse(text);
    const totals = {};
    for (const [, name, amount] of back.slice(1)) totals[name] = (totals[name] ?? 0) + Number(amount);
    const report = Object.entries(totals)
      .sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1))
      .map(([name, sum], i) => (i + 1 + ".").padEnd(5) + name.padEnd(14) + sum.toFixed(2).padStart(12))
      .join("\n");
    check += text.length + back.length + report.length + back[6][3].length;
  }
  return check;
}

const expected = 1404816;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
