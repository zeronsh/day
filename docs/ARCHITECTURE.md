# Day: architecture

Goal: the fastest *interpreter-tier* JavaScript engine that still counts as lightweight (small binary, fast startup,
no JIT), targeting 2-2.5x quickjs-ng, while keeping the door open for later tiers. Measured, not asserted: see `bench/`.

## Measurements that fixed the design (Apple M4 Pro, `for (i<N) s=s+1`-shaped loop)
| engine | ns/iteration |
|---|---|
| bellard quickjs | 9.6 | 
| quickjs-ng 0.18 | 8.1 |
| V8 `--jitless` | 5.9 |
| JSC interpreter (`JSC_useJIT=false`) | 4.2 |
| Day dispatch prototype (hand-assembled bytecode) | 2.5 |

- **Conditional jumps are real branches.** Computing the next pc with `csel` makes pc data-dependent on the compare and
  serialises the loop: 5.05 -> 2.53 ns. Any handler choosing between two pcs must branch.
- `(Value, bool)` returns in x0/x1: `or_return` costs nothing. Use it everywhere.

## Interpreter
- Handlers are `proc "preserve/none"` ending in `return #must_tail disp[u8(next)](next, pc, ...)`. VM state is pinned in
  registers: `ins, pc, base, disp, vm, k, tag(=TAG_INT)`. The next instruction word is loaded by the dispatcher and passed in.
- **Fast paths are frameless.** No non-tail calls in a hot handler, or LLVM adds a prologue. Slow work goes to a separate
  `#force_no_inline` preserve/none handler reached with `#must_tail`. Verify with `objdump -d`: no `stp x29, x30` in a fast path.
- 64-bit instruction words, 16-bit operands: no wide/narrow forms. Inline caches live **in the instruction stream** behind the
  instruction. The interpreter quickens by rewriting the opcode byte (`GetProp` -> `GetPropInline`...).
- JS->JS calls never recurse natively and never copy arguments (see frame layout in bytecode.odin). Native code re-enters via `call`.
- Handlers sync `vm.pc`, `vm.base`, `vm.top` before any runtime call that may allocate (slow path), throw or run JS.
- Exceptions: failing runtime calls return ok=false with `vm.exception` set; the handler tail-calls the unwinder, which searches
  `code.handlers` frame by frame up to the nearest `Exit` boundary.

## Values, heap, GC
- NaN-boxing with raw pointers (value.odin). One heap region reserved up front; shapes are 32-bit compressed ids.
- Non-moving, mark-sweep, size-class blocks with **bump allocation into free runs**. Sticky mark bits make it generational:
  minor GCs keep marks, major GCs clear them. Write barrier: if `owner.gc & BLACK` then remember; the header is usually
  already loaded, so the barrier is a bit test.
- Roots: VM stack and native stack/registers, both scanned **conservatively, interior pointers included**; everything else is
  precise. Hence native code uses plain pointers with no handles. The one rule: never hold the only reference to a cell in
  malloc'd or Odin-allocator memory.

## Objects
- 16-byte header (`shape,kind,flags,gc,inline_cap` + butterfly pointer). `{x,y}` is 32 bytes. See layout.odin.
- Shapes hold prototype, last key, attributes, slot count, transitions; a hash table is built lazily. Deleting or churning objects
  move to dictionary mode with a unique shape id that changes on every structural change, so shape-id equality always proves layout.
- **Prototype lookups** cache (receiver shape, `vm.proto_epoch`, holder slot address). Structural changes to an object flagged
  `Proto_Cached` bump the epoch. One compare validates a chain of any depth.
- The global object stores each property in a `Box`, so a global access is one pointer from the instruction stream and one load.
- Array holes are EMPTY; anything that cannot be a plain dense read sets `Slow_Elements`.

## Strings
Latin1 / UTF-16 flat, ropes, slices, interned atoms (pointer equality). Property keys are atoms, symbols or tagged indices.

## Variables
Registers unless captured. Captured and never reassigned after an initialisation that precedes the closure => captured **by value**.
Otherwise a `Box`, allocated per loop iteration where the spec demands it. No scope objects, except `with` and sloppy direct eval.

## Tiering hooks (kept open on purpose)
- `disp` is a writable per-VM table: a sampling timer can swap back-edge/call entries for profiling or interrupt handlers, so
  hotness detection has **zero** steady-state cost. `Code.hot`, `Code.jit` and `LoopHint` (OSR anchor) are reserved.
- Quickened opcodes and in-stream ICs are the type feedback a baseline or optimising tier needs; all JS state lives in
  base-relative stack slots at every instruction boundary, so OSR entry/exit needs no frame translation.
