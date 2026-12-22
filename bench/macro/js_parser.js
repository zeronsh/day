const KEYWORDS = new Set(["function", "return", "if", "else", "while", "let", "const", "for", "true", "false", "null", "new"]);
const PRECEDENCE = { "||": 1, "&&": 2, "===": 3, "!==": 3, "<": 4, ">": 4, "<=": 4, ">=": 4, "+": 5, "-": 5, "*": 6, "/": 6, "%": 6 };
const PUNCTUATORS = ["===", "!==", "=>", "&&", "||", "<=", ">=", "++", "+=", "-="];

class Lexer {
  constructor(source) {
    this.source = source;
    this.at = 0;
    this.type = "";
    this.value = "";
    this.next();
  }
  skipSpace() {
    const { source } = this;
    for (;;) {
      const c = source.charCodeAt(this.at);
      if (c === 32 || c === 10 || c === 9) this.at++;
      else if (c === 47 && source.charCodeAt(this.at + 1) === 47) {
        while (this.at < source.length && source.charCodeAt(this.at) !== 10) this.at++;
      } else return;
    }
  }
  next() {
    this.skipSpace();
    const { source } = this;
    const start = this.at;
    if (start >= source.length) {
      this.type = "eof";
      this.value = "";
      return;
    }
    let c = source.charCodeAt(start);
    if ((c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c === 95 || c === 36) {
      do c = source.charCodeAt(++this.at);
      while ((c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c === 95 || c === 36);
      this.value = source.slice(start, this.at);
      this.type = KEYWORDS.has(this.value) ? "keyword" : "name";
    } else if (c >= 48 && c <= 57) {
      do c = source.charCodeAt(++this.at);
      while ((c >= 48 && c <= 57) || c === 46);
      this.type = "number";
      this.value = source.slice(start, this.at);
    } else if (c === 34) {
      this.at = source.indexOf('"', start + 1) + 1;
      this.type = "string";
      this.value = source.slice(start + 1, this.at - 1);
    } else {
      this.type = "punctuator";
      this.value = PUNCTUATORS.find((p) => source.startsWith(p, start)) ?? source[start];
      this.at += this.value.length;
    }
  }
}

class Parser {
  constructor(source) {
    this.lexer = new Lexer(source);
  }
  is(value) {
    return this.lexer.value === value && this.lexer.type !== "string";
  }
  eat(value) {
    if (!this.is(value)) return false;
    this.lexer.next();
    return true;
  }
  expect(value) {
    if (!this.eat(value)) throw new SyntaxError(`expected ${value}, got ${this.lexer.value} at ${this.lexer.at}`);
  }
  name() {
    const { value } = this.lexer;
    if (this.lexer.type !== "name") throw new SyntaxError("expected name, got " + value);
    this.lexer.next();
    return value;
  }
  program() {
    const body = [];
    while (this.lexer.type !== "eof") body.push(this.statement());
    return { type: "Program", body };
  }
  block() {
    const body = [];
    this.expect("{");
    while (!this.eat("}")) body.push(this.statement());
    return { type: "Block", body };
  }
  statement() {
    if (this.is("{")) return this.block();
    if (this.eat("function")) return { type: "Function", name: this.name(), params: this.params(), body: this.block() };
    if (this.is("let") || this.is("const")) {
      const kind = this.lexer.value;
      this.lexer.next();
      const name = this.name();
      this.expect("=");
      const init = this.expression();
      this.expect(";");
      return { type: "Variable", kind, name, init };
    }
    if (this.eat("return")) {
      const argument = this.is(";") ? null : this.expression();
      this.expect(";");
      return { type: "Return", argument };
    }
    if (this.eat("if")) {
      this.expect("(");
      const test = this.expression();
      this.expect(")");
      const consequent = this.statement();
      return { type: "If", test, consequent, alternate: this.eat("else") ? this.statement() : null };
    }
    if (this.eat("while")) {
      this.expect("(");
      const test = this.expression();
      this.expect(")");
      return { type: "While", test, body: this.statement() };
    }
    const expression = this.expression();
    this.expect(";");
    return { type: "Expression", expression };
  }
  params() {
    const params = [];
    this.expect("(");
    while (!this.eat(")")) {
      params.push(this.name());
      this.eat(",");
    }
    return params;
  }
  expression() {
    const left = this.binary(0);
    for (const operator of ["=", "+=", "-="]) {
      if (this.eat(operator)) return { type: "Assign", operator, left, right: this.expression() };
    }
    return left;
  }
  binary(minimum) {
    let left = this.unary();
    for (;;) {
      const operator = this.lexer.value;
      const precedence = this.lexer.type === "punctuator" ? PRECEDENCE[operator] : undefined;
      if (precedence === undefined || precedence <= minimum) return left;
      this.lexer.next();
      left = { type: "Binary", operator, left, right: this.binary(precedence) };
    }
  }
  unary() {
    if (this.eat("!")) return { type: "Unary", operator: "!", argument: this.unary() };
    if (this.eat("-")) return { type: "Unary", operator: "-", argument: this.unary() };
    let e = this.primary();
    for (;;) {
      if (this.eat(".")) e = { type: "Member", object: e, property: this.name() };
      else if (this.eat("[")) {
        e = { type: "Index", object: e, index: this.expression() };
        this.expect("]");
      } else if (this.eat("(")) e = { type: "Call", callee: e, args: this.list(")") };
      else return e;
    }
  }
  list(end) {
    const items = [];
    while (!this.eat(end)) {
      items.push(this.expression());
      this.eat(",");
    }
    return items;
  }
  primary() {
    const { type, value } = this.lexer;
    this.lexer.next();
    if (type === "number") return { type: "Literal", value: Number(value) };
    if (type === "string") return { type: "Literal", value };
    if (type === "name") return { type: "Name", name: value };
    if (value === "true" || value === "false") return { type: "Literal", value: value === "true" };
    if (value === "null") return { type: "Literal", value: null };
    if (value === "new") return { type: "New", callee: this.primary(), args: this.eat("(") ? this.list(")") : [] };
    if (value === "[") return { type: "Array", elements: this.list("]") };
    if (value === "(") {
      const e = this.expression();
      this.expect(")");
      return e;
    }
    throw new SyntaxError("unexpected " + value);
  }
}

const printers = {
  Program: (n) => n.body.map(print_).join("\n"),
  Block: (n) => "{" + n.body.map(print_).join("") + "}",
  Function: (n) => `function ${n.name}(${n.params.join(",")})${print_(n.body)}`,
  Variable: (n) => `${n.kind} ${n.name}=${print_(n.init)};`,
  Return: (n) => (n.argument ? `return ${print_(n.argument)};` : "return;"),
  If: (n) => `if(${print_(n.test)})${print_(n.consequent)}${n.alternate ? "else " + print_(n.alternate) : ""}`,
  While: (n) => `while(${print_(n.test)})${print_(n.body)}`,
  Expression: (n) => print_(n.expression) + ";",
  Assign: (n) => print_(n.left) + n.operator + print_(n.right),
  Binary: (n) => `(${print_(n.left)}${n.operator}${print_(n.right)})`,
  Unary: (n) => n.operator + print_(n.argument),
  Member: (n) => print_(n.object) + "." + n.property,
  Index: (n) => `${print_(n.object)}[${print_(n.index)}]`,
  Call: (n) => `${print_(n.callee)}(${n.args.map(print_).join(",")})`,
  New: (n) => `new ${print_(n.callee)}(${n.args.map(print_).join(",")})`,
  Array: (n) => `[${n.elements.map(print_).join(",")}]`,
  Literal: (n) => (typeof n.value === "string" ? `"${n.value}"` : String(n.value)),
  Name: (n) => n.name,
};
function print_(node) {
  return printers[node.type](node);
}

const SOURCE = `
function quicksort(items, low, high) {
  // partition around the middle element
  if (low >= high) return items;
  let pivot = items[(low + high) / 2];
  let left = low; let right = high;
  while (left <= right) {
    while (items[left] < pivot) left += 1;
    while (items[right] > pivot) right -= 1;
    if (left <= right) { let t = items[left]; items[left] = items[right]; items[right] = t; left += 1; right -= 1; }
  }
  quicksort(items, low, right);
  return quicksort(items, left, high);
}
function describe(node, depth) {
  const label = node.name + " (" + node.children.length + ")";
  if (depth > 10 && !node.expanded || node.hidden === true) return null;
  else return [label, describe(node.children[0], depth + 1), new Point(1, 2.5 * -depth).norm()];
}
`;

function main() {
  const source = SOURCE.repeat(8);
  let length = 0;
  for (let i = 0; i < 95; i++) {
    const printed = print_(new Parser(source).program());
    length += printed.length;
    if (i === 0 && print_(new Parser(printed).program()) !== printed) throw new Error("printing is not stable");
  }
  return length;
}

const expected = 471105;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
