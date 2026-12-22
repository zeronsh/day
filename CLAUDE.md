# Day: rules for contributors (human or agent)

JavaScript engine in Odin (`odin version dev-2026-12`). Read docs/ARCHITECTURE.md, then src/{value,layout,bytecode,ast,vm,stubs}.odin.

## Layout
One package `src/` (package day), CLI in `cmd/day`. Build: `./build.sh debug|release [out]`. Tests: `tests/`. Benchmarks: `bench/`.
`src/stubs.odin` holds panicking stubs grouped by owner: implement in your own file, delete the stub. Signatures there are the
contract; you may extend the API freely, but change an existing signature only if it is truly wrong, fix every user, and say so.

## Code
- Runtime code is `proc "contextless"` and returns `(T, bool)`; use `or_return`. Need core: libs? `context = vm.ctx` locally, slow paths only.
- Lexer/parser/compiler use the normal Odin convention and an arena `context.allocator`.
- Odin syntax reminder: guaranteed tail call is `return #must_tail f(args)` with a non-void return type.
- Performance is the product. Hot code: check the assembly, measure before/after, keep numbers in the commit message. Never claim an unmeasured win.
- No benchmark-specific hacks: an optimisation must be semantically correct and general.
- Comments explain why, tersely. No dead code, no TODO litter (put follow-ups in your final report).

## Git
- Work in your own worktree and branch; edit files you own. For small fixes elsewhere, go ahead but keep them minimal.
- Land early and often: `git fetch -q && git rebase origin/main && ./build.sh debug && <smoke tests> && git push origin HEAD:main`; on rejection repeat. main must always build.
  Never force-push main, never rewrite others' commits.

## Commands and machine etiquette
- Shared 14-core machine with ~10 GB free disk and other agents. Keep every script or check to about a minute; split slow suites into
  independent shards and run them in parallel in one call, at most 4 jobs. Put a time limit on each JS test (macOS has no `timeout`:
  `perl -e 'alarm 10; exec @ARGV' cmd args`). Don't skip tests to save time.
- Benchmark with few jobs running, best-of-N, and compare engines interleaved in the same session.
- Temporary files go in your worktree's `build/` (ignored). Don't delete things you didn't create.
- Shared, read-only: `~/.cache/day-engines/{quickjs-ng,quickjs-bellard,test262}`; JSC is
  `/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc` (`JSC_useJIT=false`), V8 is `node --jitless`.
  Reference engines may inform design, but do not copy their source.
