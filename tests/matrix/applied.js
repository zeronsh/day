for (const [name, f] of targets) {
  if (!part(name) || local.test(name)) continue;
  for (const t of names) row(name, t, function* () {
    for (const l of lists) if (fits(name, t, l)) { const args = l.map((x) => reps[x]()); yield [l.join(), (me) => { const r = Reflect.apply(f, me, args); return [r, args[0]]; }]; }
  });
}
