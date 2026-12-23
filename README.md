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

- **Correct:** passes 83% of all test262 files. The rest are skipped, mostly `Intl` and proposals.
- **Early:** the API may still change.

## Benchmarks

The speed columns show how many times faster Day is. All engines run as interpreters, with any JIT turned off.

| Engine | V8-v7 score | V8-v7 | Are We Fast Yet | Octane | Memory vs Day | Binary | Startup |
|---|--:|--:|--:|--:|--:|--:|--:|
| **Day** | **15,683** | | | | 1x | 1.44 MB | **2.1 ms** |
| Ibex | 11,078 | 1.4x | 1.6x | 1.7x ¹ | 2.6x | 4.00 MB | 2.5 ms |
| Node | 5,058 | 3.1x | 3.2x | – | 6.3x | 88 MB | 17 ms |
| Hermes | 4,992 | 3.1x | 2.7x | – | 3.0x | 4.55 MB | 4.5 ms |
| Brimstone | 4,901 | 3.2x | 3.3x | – | 10x | 7.22 MB | 2.8 ms |
| JavaScriptCore | 4,522 | 3.5x | 2.8x | 2.8x | 7.9x | – | 5.2 ms |
| QuickJS | 2,944 | 5.3x | 4.2x | – | **0.75x** | 2.14 MB | 2.7 ms |
| quickjs-ng | 2,697 | 5.8x | 4.6x | 4.5x | 0.81x | **1.12 MB** | 2.5 ms |
| Luau ² | – | – | 2.8x | – | 1.3x | 2.30 MB | 2.6 ms |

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

- **Where Day doesn't win:** both QuickJS versions use less memory, quickjs-ng is smaller, and Octane's CodeLoad is a tie with JavaScriptCore. Some very small built-in calls are slower than in other engines.
- **Bias:** we ran these ourselves, and tuned Day using these benchmarks. Hermes and Ibex ran precompiled bytecode, so they skip parsing.
- **Method:** Apple M4 Pro, macOS 27, December 2026, just before 0.0.1. Median of 3 rounds, geometric mean across programs. Memory is peak use on Are We Fast Yet, binaries are stripped, and startup is an empty script.
- **Versions:** Ibex `df9e718`, Node 22.20 `--jitless`, Hermes `d741d1a`, Brimstone `3688945`, the system JavaScriptCore, QuickJS `6daaa0f`, quickjs-ng `664effe`.
- **Raw data:** [engines-m4pro.jsonl](bench/results/engines-m4pro.jsonl)

MIT licensed.
