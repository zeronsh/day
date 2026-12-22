package quickjs

import "base:intrinsics"
import day "../../src"

VM :: day.VM
Value :: day.Value
Cell :: day.Cell
Object :: day.Object
Key :: day.Key

when !day.QUICKJS || !day.EMBED { #panic("build the layer with -define:DAY_EMBED=true -define:DAY_QUICKJS=true") }

JSValue :: struct { u: u64, tag: i64 }
JSAtom :: u32
JSClassID :: u32

TAG_BIG_INT :: i64(-9)
TAG_SYMBOL :: i64(-8)
TAG_STRING :: i64(-7)
TAG_MODULE :: i64(-3)
TAG_BYTECODE :: i64(-2)
TAG_OBJECT :: i64(-1)
TAG_INT :: i64(0)
TAG_BOOL :: i64(1)
TAG_NULL :: i64(2)
TAG_UNDEFINED :: i64(3)
TAG_UNINITIALIZED :: i64(4)
TAG_EXCEPTION :: i64(6)
TAG_SHORT_BIG_INT :: i64(7)
TAG_FLOAT64 :: i64(8)

JS_NULL :: JSValue{0, TAG_NULL}
JS_UNDEFINED :: JSValue{0, TAG_UNDEFINED}
JS_UNINITIALIZED :: JSValue{0, TAG_UNINITIALIZED}
JS_EXCEPTION :: JSValue{0, TAG_EXCEPTION}

tag_of :: #force_inline proc "contextless" (v: JSValue) -> i64 { return i64(i32(v.tag)) }

is_counted :: #force_inline proc "contextless" (v: JSValue) -> bool { return i32(v.tag) < 0 && i32(v.tag) != i32(TAG_MODULE) }

to_js :: #force_inline proc "contextless" (v: Value) -> JSValue {
	if day.is_cell(v) {
		kind := day.as_cell(v).kind
		return {u64(v), kind >= .Object ? TAG_OBJECT : cell_tag(kind)}
	}
	if day.is_int(v) { return {u64(u32(v)), TAG_INT} }
	if day.is_number(v) { return {u64(v) - day.DOUBLE_OFFSET, TAG_FLOAT64} }
	switch v {
	case day.TRUE: return {1, TAG_BOOL}
	case day.FALSE: return {0, TAG_BOOL}
	case day.NULL: return JS_NULL
	case day.EXC: return JS_EXCEPTION
	}
	return JS_UNDEFINED
}

cell_tag :: #force_inline proc "contextless" (kind: day.Kind) -> i64 {
	#partial switch kind {
	case .String: return TAG_STRING
	case .Symbol: return TAG_SYMBOL
	case .BigInt: return TAG_BIG_INT
	}
	return TAG_BYTECODE
}

from_js :: #force_inline proc "contextless" (vm: ^VM, v: JSValue) -> Value {
	tag := i32(v.tag)
	if tag < 0 { return tag == i32(TAG_MODULE) ? day.UNDEFINED : Value(v.u) }
	if tag == i32(TAG_INT) { return day.from_int(i32(u32(v.u))) }
	if tag == i32(TAG_FLOAT64) { return day.from_f64(transmute(f64)v.u) }
	return from_js_rare(vm, v)
}

from_js_rare :: proc "contextless" (vm: ^VM, v: JSValue) -> Value {
	switch tag_of(v) {
	case TAG_BOOL: return day.from_bool(u32(v.u) != 0)
	case TAG_NULL: return day.NULL
	case TAG_SHORT_BIG_INT: return day.from_cell(day.big_from_i64(vm, i64(v.u)))
	}
	return day.UNDEFINED
}

object_of :: #force_inline proc "contextless" (v: JSValue) -> ^Object { return i32(v.tag) == i32(TAG_OBJECT) ? (^Object)(uintptr(v.u)) : nil }

COUNT_FREE :: u16(0)
COUNT_ZERO :: u16(1)
COUNT_HIGH :: u16(0xfdfe)
COUNT_SPILLED :: u16(0xfdff)
COUNT_FIXED :: u16(0x10000 - ATOMS_MAX)
COUNTS_BYTES :: uint(day.RESERVE_BYTES) >> day.GRANULE_SHIFT * size_of(u16)

granule_of :: #force_inline proc "contextless" (rt: ^Runtime, cell: uintptr) -> u32 { return u32((cell - rt.base) >> day.GRANULE_SHIFT) }
cell_at :: #force_inline proc "contextless" (rt: ^Runtime, g: u32) -> ^Cell { return (^Cell)(rt.base + uintptr(g) << day.GRANULE_SHIFT) }

retain_cell :: #force_inline proc "contextless" (rt: ^Runtime, cell: uintptr) { retain_granule(rt, granule_of(rt, cell)) }

retain_granule :: #force_inline proc "contextless" (rt: ^Runtime, g: u32) {
	n := rt.counts[g]
	if intrinsics.expect(n - 1 < COUNT_HIGH - 1, true) { rt.counts[g] = n + 1 } else { retain_rare(rt, g) }
}

release_granule :: #force_inline proc "contextless" (rt: ^Runtime, g: u32) {
	n := rt.counts[g]
	if intrinsics.expect(n - 2 < COUNT_HIGH - 1, true) { rt.counts[g] = n - 1 } else { release_rare(rt, g) }
}

retain_rare :: #force_no_inline proc "contextless" (rt: ^Runtime, g: u32) {
	switch rt.counts[g] {
	case COUNT_FREE:
		rt.counts[g] = COUNT_ZERO + 1
		day.vec_push(&rt.listed, g)
	case COUNT_HIGH:
		context = rt.vm.ctx
		rt.counts[g] = COUNT_SPILLED
		rt.spilled[g] = int(COUNT_HIGH)
	case COUNT_SPILLED:
		context = rt.vm.ctx
		rt.spilled[g] += 1
	}
}

release_rare :: #force_no_inline proc "contextless" (rt: ^Runtime, g: u32) {
	if rt.counts[g] != COUNT_SPILLED { return }
	context = rt.vm.ctx
	n := rt.spilled[g] - 1
	if n > int(COUNT_HIGH) / 2 {
		rt.spilled[g] = n
		return
	}
	delete_key(&rt.spilled, g)
	rt.counts[g] = COUNT_ZERO + u16(n)
}

retain :: #force_inline proc "contextless" (rt: ^Runtime, v: JSValue) { if is_counted(v) { retain_cell(rt, uintptr(v.u)) } }
release :: #force_inline proc "contextless" (rt: ^Runtime, v: JSValue) { if is_counted(v) { release_granule(rt, granule_of(rt, uintptr(v.u))) } }

own :: #force_inline proc "contextless" (ctx: ^Context, v: Value) -> JSValue {
	r := to_js(v)
	if r.tag < 0 { retain_cell(ctx.rt, uintptr(r.u)) }
	return r
}

own_result :: #force_inline proc "contextless" (ctx: ^Context, v: Value, ok: bool) -> JSValue {
	if ok && !ctx.vm.embed.stopping { return own(ctx, v) }
	if ok { ctx.vm.exception = ctx.vm.embed.stopped }
	return JS_EXCEPTION
}

take :: #force_inline proc "contextless" (ctx: ^Context, v: JSValue) -> Value {
	r := from_js(ctx.vm, v)
	release(ctx.rt, v)
	return r
}

@(export, link_name = "JS_DupValue")
dup_value :: proc "c" (ctx: ^Context, v: JSValue) -> JSValue {
	retain(ctx.rt, v)
	return v
}

@(export, link_name = "JS_DupValueRT")
dup_value_rt :: proc "c" (rt: ^Runtime, v: JSValue) -> JSValue {
	retain(rt, v)
	return v
}

@(export, link_name = "JS_FreeValue")
free_value :: proc "c" (ctx: ^Context, v: JSValue) { release(ctx.rt, v) }

@(export, link_name = "JS_FreeValueRT")
free_value_rt :: proc "c" (rt: ^Runtime, v: JSValue) { release(rt, v) }
