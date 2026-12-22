let calls = 0;
try {
  JSON.stringify([], (key, value) => (calls++, [value]), 10);
} catch (e) {
  print(e.name, calls < 20000);
}
