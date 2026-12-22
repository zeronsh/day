for (const value of ["text", undefined, null, 1, { a: 1 }]) {
  const e = new Error("x");
  e.stack = value;
  const heir = Object.create(new Error("y"));
  heir.stack = value;
  console.log(e.stack === value, heir.stack === value);
}
