# Day

A small, fast JavaScript engine written in Odin, made for embedding. No JIT.

```toml
[dependencies]
day = { git = "https://github.com/zeronsh/day", tag = "v0.0.1" }
```

```rust
use day::Vm;

fn main() -> day::Result<()> {
    let mut vm = Vm::new()?;
    vm.enter(|scope| {
        scope.set("add", scope.function("add", |_, (a, b): (f64, f64)| Ok(a + b))?)?;
        let n: f64 = scope.eval("app.js", "[1, 2, 3].reduce((s, x) => add(s, x), 0)")?.to(scope)?;
        println!("{n}");
        Ok(())
    })
}
```

For C and C++, download a [release](https://github.com/zeronsh/day/releases) and include `day.h`.

- **Fast:** scores 15,683 on V8-v7 on an M4 Pro. quickjs-ng scores 2,697.
- **Correct:** passes 83% of all test262 files. The rest are skipped, mostly `Intl` and proposals.
- **Early:** the API may still change.

MIT licensed.
