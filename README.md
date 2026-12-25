# Day

A small, fast JavaScript engine written in [Dream](https://github.com/zeronsh/dream), made for embedding. No JIT.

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

- **Correct:** passes 83% of all test262 files. The rest are skipped, mostly `Intl` and proposals.
- **Early:** the API may still change.
- **Runs on:** Linux and Windows on x86-64 with AVX2, Linux on ARM64, Macs with Apple silicon.

## Benchmarks

### Speed

Each x is how many times faster Day is. All engines run as interpreters, with any JIT turned off.

| Engine | V8-v7 score | V8-v7 | Are We Fast Yet | Octane |
|---|--:|--:|--:|--:|
| **Day** | **15,683** | | | |
| Ibex | 11,078 | 1.4x | 1.6x | 1.7x ¹ |
| Node | 5,058 | 3.1x | 3.2x | – |
| Hermes | 4,992 | 3.1x | 2.7x | – |
| Brimstone | 4,901 | 3.2x | 3.3x | – |
| JavaScriptCore | 4,522 | 3.5x | 2.8x | 2.8x |
| QuickJS | 2,944 | 5.3x | 4.2x | – |
| quickjs-ng | 2,697 | 5.8x | 4.6x | 4.5x |
| Luau ² | – | – | 2.8x | – |

– not measured. ¹ Only the 11 of 16 scores Ibex finished. ² Runs the same programs written in Luau.

<details>
<summary>Each V8-v7 test</summary>

| Test | Ibex | Node | Hermes | Brimstone | JavaScriptCore | QuickJS | quickjs-ng |
|---|--:|--:|--:|--:|--:|--:|--:|
| Richards | 1.4x | 3.3x | 3.0x | 2.7x | 2.5x | 4.1x | 4.9x |
| DeltaBlue | 1.3x | 3.8x | 3.1x | 2.8x | 3.7x | 4.5x | 5.7x |
| Crypto | 2.2x | 3.2x | 2.0x | 2.1x | 2.2x | 4.3x | 3.7x |
| RayTrace | 1.2x | 3.0x | 2.5x | 4.8x | 3.2x | 5.4x | 6.5x |
| EarleyBoyer | 1.2x | 2.4x | 2.7x | 3.9x | 2.9x | 5.7x | 5.7x |
| RegExp | 1.1x | 3.0x | 13x | 5.1x | 14x | 25x | 27x |
| Splay | 1.3x | 2.6x | 3.1x | 2.5x | 2.2x | 3.2x | 4.2x |
| NavierStokes | 2.0x | 3.7x | 1.8x | 3.0x | 3.3x | 3.3x | 2.9x |

</details>

### Memory and size

Peak memory of the whole process, lower is better.

| Engine | Empty script | Are We Fast Yet | V8-v7 | Binary | Startup |
|---|--:|--:|--:|--:|--:|
| **Day** | 1.6 MB | 3.7 MB | 143 MB | 1.44 MB | **2.1 ms** |
| Ibex | 2.0 MB | 9.6 MB | 611 MB | 4.00 MB | 2.5 ms |
| Node | 11.7 MB | 23.1 MB | 387 MB | 88 MB | 17 ms |
| Hermes | 3.0 MB | 11.1 MB | 218 MB | 4.55 MB | 4.5 ms |
| Brimstone | 2.8 MB | 37.8 MB | 1085 MB | 7.22 MB | 2.8 ms |
| JavaScriptCore | 4.7 MB | 29.2 MB | 203 MB | – | 5.2 ms |
| QuickJS | **1.5 MB** | **2.8 MB** | **124 MB** | 2.14 MB | 2.7 ms |
| quickjs-ng | 1.6 MB | 3.0 MB | 167 MB | **1.12 MB** | 2.5 ms |
| Luau | 1.8 MB | 4.8 MB | – | 2.30 MB | 2.6 ms |

Are We Fast Yet is the geometric mean of its 14 programs. V8-v7 runs for a fixed time, so faster engines do more work in it. Embedded, each extra VM takes about 0.2 MB of RAM. On Windows it also reserves 3.5 MB.

<details>
<summary>Each Are We Fast Yet program, in MB</summary>

| Program | Day | Ibex | Node | Hermes | Brimstone | JavaScriptCore | QuickJS | quickjs-ng | Luau |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| Bounce | 2.6 | 6.6 | 17.5 | 7.2 | 272 | 30.1 | 1.8 | 1.9 | 3.1 |
| CD | 5.3 | 15.7 | 52.6 | 29.9 | 141 | 152 | 3.7 | 3.6 | 7.1 |
| DeltaBlue | 21.9 | 21.2 | 65.7 | 32.3 | 73.5 | 40.7 | 15.2 | 24.9 | 53.3 |
| Havlak | 23.4 | 261 | 67.3 | 36.9 | 832 | 276 | 26.7 | 32.5 | 73.9 |
| Json | 4.9 | 23.5 | 22.6 | 32.1 | 111 | 40.6 | 2.9 | 3.3 | 7.3 |
| List | 2.3 | 5.2 | 15.0 | 7.1 | 7.4 | 7.9 | 1.7 | 1.7 | 2.4 |
| Mandelbrot | 1.8 | 2.2 | 15.3 | 3.0 | 3.0 | 4.9 | 1.6 | 1.7 | 2.1 |
| NBody | 2.4 | 6.6 | 17.8 | 7.1 | 36.9 | 40.2 | 1.7 | 1.7 | 2.3 |
| Permute | 1.9 | 2.4 | 13.1 | 3.4 | 3.2 | 5.2 | 1.6 | 1.6 | 2.2 |
| Queens | 2.3 | 6.5 | 15.0 | 7.1 | 15.2 | 16.1 | 1.6 | 1.7 | 2.2 |
| Richards | 2.4 | 2.9 | 15.3 | 3.9 | 4.0 | 5.7 | 2.0 | 2.0 | 2.8 |
| Sieve | 2.3 | 6.9 | 15.0 | 26.5 | 138 | 145 | 1.9 | 2.0 | 2.6 |
| Storage | 5.2 | 63.1 | 50.4 | 32.0 | 560 | 266 | 2.4 | 2.7 | 6.3 |
| Towers | 2.0 | 2.8 | 14.1 | 4.4 | 3.8 | 5.5 | 1.6 | 1.7 | 2.3 |

</details>

### Notes

- **Where Day doesn't win:** both QuickJS versions use less memory on most programs, and quickjs-ng is smaller. Octane's CodeLoad is a tie with JavaScriptCore, and there Day peaks at 483 MB against 170 MB for quickjs-ng. Some very small built-in calls are slower than in other engines.
- **Bias:** we ran these ourselves, and tuned Day using these benchmarks. Hermes and Ibex ran precompiled bytecode, so they skip parsing.
- **Method:** Apple M4 Pro, macOS 27, December 2026, just before 0.0.1. Median of 3 rounds, geometric mean across programs. Binaries are stripped. Startup is the median of 60 runs of an empty script.
- **Versions:** Ibex `df9e718`, Node 22.20 `--jitless`, Hermes `d741d1a`, Brimstone `3688945`, the system JavaScriptCore, QuickJS `6daaa0f`, quickjs-ng `664effe`.
- **Raw data:** [engines-m4pro.jsonl](bench/results/engines-m4pro.jsonl)

MIT licensed.
