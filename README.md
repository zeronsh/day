# Day

A small, fast JavaScript engine written in [Dream](https://github.com/zeronsh/dream), made for embedding. No JIT.

```toml
[dependencies]
day = { git = "https://github.com/zeronsh/day", tag = "v0.1.1" }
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

In Dream, run `dream add https://github.com/zeronsh/day --folder=bindings/dream --commit=v0.1.1 --accept`:

```dream
use day.{JsError, Vm}
use std.c.Foreign

fn main()
    needs Out, Foreign, Alloc
    fails JsError
{
    var vm = Vm.new(())?
    defer { vm.close(); }
    vm.function("add", move |js, args| Number(args.number(0)? + args.number(1)?))?
    let n = vm.enter(|js| js.eval("app.js", "[1, 2, 3].reduce((s, x) => add(s, x), 0)")?.number()?)?
    Out.println("{n}")
}
```

Put the shared library from a [release](https://github.com/zeronsh/day/releases) into `lib` and build with `--library-path=lib --rpath=@loader_path/lib`, or `--rpath=$ORIGIN/lib` on Linux. A larger example is in [plugins.dream](bindings/dream/examples/plugins.dream).

For C and C++, download a [release](https://github.com/zeronsh/day/releases) and include `day.h`.

- **Correct:** passes 83% of all test262 files. The rest are skipped, mostly `Intl` and proposals.
- **Early:** the API may still change.
- **Runs on:** Linux and Windows on x86-64 with SSE4.2 (most processors since 2011), Linux on ARM64, Macs with Apple silicon.

## Benchmarks

### Speed

Each x is how many times faster Day is. All engines run as interpreters, with any JIT turned off.

| Engine | V8-v7 score | V8-v7 | Are We Fast Yet | Octane |
|---|--:|--:|--:|--:|
| **Day** | **16,128** | | | |
| Ibex | 10,193 | 1.6x | 1.7x | 1.8x ¹ |
| Node | 4,812 | 3.4x | 3.4x | – |
| Hermes | 4,759 | 3.4x | 2.9x | – |
| Brimstone | 4,419 | 3.6x | 3.6x | – |
| JavaScriptCore | 4,397 | 3.7x | 2.9x | 3.0x |
| QuickJS | 2,776 | 5.8x | 4.5x | – |
| quickjs-ng | 2,520 | 6.4x | 4.9x | 4.8x |
| Luau ² | – | – | 3.0x | – |

– not measured. ¹ Only the 11 of 16 scores Ibex finished. ² Runs the same programs written in Luau.

<details>
<summary>Each V8-v7 test</summary>

| Test | Ibex | Node | Hermes | Brimstone | JavaScriptCore | QuickJS | quickjs-ng |
|---|--:|--:|--:|--:|--:|--:|--:|
| Richards | 1.4x | 3.4x | 3.2x | 2.8x | 2.6x | 4.3x | 5.2x |
| DeltaBlue | 1.4x | 3.8x | 3.2x | 3.3x | 3.7x | 4.6x | 6.0x |
| Crypto | 2.7x | 4.1x | 2.5x | 2.4x | 2.6x | 5.3x | 4.4x |
| RayTrace | 1.2x | 3.1x | 2.6x | 5.0x | 3.4x | 5.8x | 6.7x |
| EarleyBoyer | 1.4x | 2.7x | 3.1x | 4.4x | 3.3x | 6.4x | 6.5x |
| RegExp | 1.2x | 3.2x | 14x | 5.4x | 15x | 26x | 29x |
| Splay | 1.5x | 2.7x | 3.3x | 2.7x | 2.2x | 3.4x | 4.5x |
| NavierStokes | 2.2x | 4.0x | 1.9x | 3.3x | 3.5x | 3.7x | 3.2x |

</details>

### Memory and size

Peak memory of the whole process, lower is better.

| Engine | Empty script | Are We Fast Yet | V8-v7 | Binary | Startup |
|---|--:|--:|--:|--:|--:|
| **Day** | **1.6 MB** | 3.4 MB | 140 MB | 1.21 MB | **2.3 ms** |
| Ibex | 2.0 MB | 9.6 MB | 612 MB | 4.00 MB | 2.8 ms |
| Node | 11.8 MB | 23.2 MB | 404 MB | 88 MB | 19 ms |
| Hermes | 3.0 MB | 11.2 MB | 218 MB | 4.55 MB | 5.0 ms |
| Brimstone | 2.8 MB | 37.8 MB | 1085 MB | 7.22 MB | 3.1 ms |
| JavaScriptCore | 4.6 MB | 28.4 MB | 196 MB | – | 5.7 ms |
| QuickJS | **1.6 MB** | **2.8 MB** | **123 MB** | 2.14 MB | 3.0 ms |
| quickjs-ng | **1.6 MB** | 3.0 MB | 167 MB | **1.12 MB** | 2.8 ms |
| Luau | 1.8 MB | 4.9 MB | – | 2.30 MB | 3.0 ms |

Are We Fast Yet is the geometric mean of its 14 programs. V8-v7 runs for a fixed time, so faster engines do more work in it. Embedded, each extra VM takes about 0.13 MB of RAM on a Mac and 0.24 MB on Windows.

<details>
<summary>Each Are We Fast Yet program, in MB</summary>

| Program | Day | Ibex | Node | Hermes | Brimstone | JavaScriptCore | QuickJS | quickjs-ng | Luau |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| Bounce | 2.6 | 6.6 | 17.8 | 7.3 | 272 | 30.0 | 1.8 | 1.9 | 3.0 |
| CD | 4.4 | 15.7 | 52.9 | 29.9 | 141 | 114 | 3.8 | 3.7 | 6.8 |
| DeltaBlue | 21.8 | 21.2 | 66.0 | 32.3 | 73.5 | 40.7 | 15.8 | 25.5 | 51.4 |
| Havlak | 22.2 | 261 | 67.2 | 37.0 | 832 | 276 | 27.3 | 33.4 | 78.7 |
| Json | 3.6 | 23.5 | 22.8 | 32.2 | 111 | 40.6 | 2.9 | 3.4 | 7.3 |
| List | 2.3 | 5.2 | 15.2 | 7.2 | 7.4 | 7.8 | 1.7 | 1.7 | 2.4 |
| Mandelbrot | 1.8 | 2.2 | 15.4 | 3.1 | 3.0 | 4.8 | 1.7 | 1.7 | 2.1 |
| NBody | 2.3 | 6.6 | 18.0 | 7.1 | 36.9 | 40.1 | 1.7 | 1.7 | 2.3 |
| Permute | 1.9 | 2.4 | 13.3 | 3.4 | 3.2 | 5.1 | 1.6 | 1.7 | 2.2 |
| Queens | 2.3 | 6.5 | 15.3 | 7.1 | 15.2 | 16.0 | 1.7 | 1.7 | 2.3 |
| Richards | 2.2 | 2.9 | 15.3 | 4.0 | 4.0 | 5.7 | 2.0 | 2.0 | 2.9 |
| Sieve | 2.2 | 6.9 | 15.1 | 26.6 | 138 | 145 | 2.0 | 2.1 | 2.8 |
| Storage | 3.2 | 63.1 | 50.7 | 32.0 | 560 | 259 | 2.4 | 2.7 | 6.3 |
| Towers | 2.0 | 2.8 | 14.2 | 4.5 | 3.8 | 5.4 | 1.6 | 1.7 | 2.4 |

</details>

### Notes

- **Where Day doesn't win:** both QuickJS versions use less memory on most programs, and quickjs-ng is smaller. In Octane's CodeLoad, Day peaks at 552 MB against 144 MB for quickjs-ng. Some very small built-in calls are slower than in other engines.
- **Bias:** we ran these ourselves, and tuned Day using these benchmarks. Hermes and Ibex ran precompiled bytecode, so they skip parsing.
- **Method:** Apple M4 Pro, macOS 27, December 2026, built with Dream 0.2.0. The release is built with 0.3.0, which runs these programs in the same time on average. Median of 3 rounds, geometric mean across programs. Binaries are stripped. Startup is the median of 60 runs of an empty script.
- **Versions:** Ibex `df9e718`, Node 22.20 `--jitless`, Hermes `d741d1a`, Brimstone `3688945`, the system JavaScriptCore, QuickJS `6daaa0f`, quickjs-ng `664effe`.
- **Raw data:** [engines-m4pro.jsonl](bench/results/engines-m4pro.jsonl)

MIT licensed.
