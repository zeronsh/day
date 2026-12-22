const outcome = async (f) => {
  try {
    await f();
    return "no error";
  } catch (error) {
    return error instanceof Error && error.message.length > 0;
  }
};
(async () => {
  for (const name of ["x".repeat(3000), "\u0100y".repeat(3000)]) {
    console.log(await outcome(() => import("no-such-package-" + name)));
    console.log(await outcome(() => null[name]));
    console.log(await outcome(() => ({})[name]()));
    console.log(await outcome(() => (0, eval)(name)));
  }
})();
