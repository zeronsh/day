package day

import "base:intrinsics"


@(private = "file")
round_with :: proc($OP: Intrinsic) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		v := r[ins_b(i) + FRAME_SLOTS]
		if ins_c(i) != 0 {
			if u64(v) >= t {
				r[ins_a(i)] = v
				return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
			}
			if u64(v) & t != 0 {
				x := #simd[2]f64{double_at(&r[ins_b(i) + FRAME_SLOTS], t), 0}
				when OP == .Math_Floor { y := intrinsics.simd_floor(x) }
				when OP == .Math_Ceil { y := intrinsics.simd_ceil(x) }
				when OP == .Math_Trunc { y := intrinsics.simd_trunc(x) }
				put_narrow(&r[ins_a(i)], intrinsics.simd_extract(y, 0), t)
				return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
			}
		}
		return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

@(private = "file")
extremum_with :: proc($LARGEST: bool) -> Op_Handler {
	return proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
		f := r[ins_b(i) + FRAME_SLOTS:]
		a, b := f[0], f[1]
		if ins_c(i) == 2 {
			if u64(a) & u64(b) >= t {
				x, y := i32(u32(a)), i32(u32(b))
				if (x > y) == LARGEST { r[ins_a(i)] = a } else { r[ins_a(i)] = b }
				return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
			}
			if u64(a) & t != 0 && u64(b) & t != 0 {
				x, y := num(a, t), num(b, t)
				if x > y {
					r[ins_a(i)] = LARGEST ? a : b
					return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
				}
				if x < y {
					r[ins_a(i)] = LARGEST ? b : a
					return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
				}
			}
		}
		return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
	}
}

@(private = "file")
math_sqrt_fast :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	if ins_c(i) != 0 && u64(f[1]) & t != 0 {
		put_narrow(&r[ins_a(i)], intrinsics.sqrt(u64(f[1]) < t ? double_at(&f[1], t) : f64(i32(u32(f[1])))), t)
		return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
	}
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private = "file")
math_abs_fast :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	v := f[1]
	if ins_c(i) != 0 {
		if u64(v) >= t {
			x := i32(u32(v))
			if x != min(i32) {
				r[ins_a(i)] = Value(t | u64(u32(abs(x))))
				return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
			}
		} else if u64(v) & t != 0 {
			double_put(&r[ins_a(i)], abs(double_at(&f[1], t)), t)
			return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
		}
	}
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private = "file")
math_imul_fast :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	if ins_c(i) >= 2 && u64(f[1]) & u64(f[2]) >= t {
		r[ins_a(i)] = Value(t | u64(u32(f[1]) * u32(f[2])))
		return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
	}
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private = "file")
flat_string :: #force_inline proc "contextless" (v: Value, m: u64) -> (s: ^String, start: u64, ok: bool) {
	if u64(v) & m != 0 || as_cell(v).kind != .String { return }
	s = as_string(v)
	if str_flags(s) & STR_SLICE != 0 {
		slice := str_slice_of(s)
		return slice.parent, slice.start, true
	}
	return s, 0, str_flags(s) & STR_ROPE == 0
}

@(private = "file")
code_unit :: #force_inline proc "contextless" (this, at: Value, t, m: u64) -> (unit: u16, ok: bool) {
	if u64(at) < t { return }
	s, start := flat_string(this, m) or_return
	n := u32(at)
	if n >= as_string(this).len { return 0, false }
	if str_is_latin1(s) { return u16(str_bytes(s)[start + u64(n)]), true }
	return str_units(s)[start + u64(n)], true
}

@(private = "file")
char_code_at_fast :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	if ins_c(i) != 0 {
		if unit, ok := code_unit(f[0], f[1], t, m); ok {
			r[ins_a(i)] = Value(t | u64(unit))
			return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
		}
	}
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private = "file")
code_point_at_fast :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	if ins_c(i) != 0 {
		if unit, ok := code_unit(f[0], f[1], t, m); ok && unit & 0xf800 != 0xd800 {
			r[ins_a(i)] = Value(t | u64(unit))
			return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
		}
	}
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private = "file")
char_at_fast :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	if ins_c(i) != 0 {
		if unit, ok := code_unit(f[0], f[1], t, m); ok && unit < 256 {
			r[ins_a(i)] = from_cell(vm.atoms.chars[unit])
			return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
		}
	}
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private = "file")
from_char_code_fast :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	if ins_c(i) == 1 && u64(f[1]) >= t && u32(f[1]) < 256 {
		r[ins_a(i)] = from_cell(vm.atoms.chars[u32(f[1])])
		return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
	}
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private = "file")
array_push_fast :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	this := f[0]
	if ins_c(i) == 1 && u64(this) & m == 0 {
		o := as_object(this)
		h := header(o)
		e := elem_hdr(o)
		if header_is(h, .Array) && h & HEADER_SEALED == 0 && e.len < e.cap && !indexed_protos(vm) {
			n := e.len
			o.bf[n] = f[1]
			e.len = n + 1
			r[ins_a(i)] = Value(t | u64(n + 1))
			if intrinsics.expect(h & HEADER_BLACK != 0, false) { return #must_tail op_barrier_at(Ins(this), pc[1:], r, d, vm, o.bf[n:], t, m, acc, prev) }
			return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
		}
	}
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private = "file")
array_pop_fast :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	this := f[0]
	if u64(this) & m == 0 {
		o := as_object(this)
		if header_is(header(o), .Array) {
			e := elem_hdr(o)
			if e.len != 0 && o.bf[e.len - 1] != EMPTY {
				n := e.len - 1
				v := o.bf[n]
				o.bf[n] = EMPTY
				e.len = n
				r[ins_a(i)] = v
				return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
			}
		}
	}
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private = "file")
is_array_fast :: proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	f := r[ins_b(i) + THIS_SLOT:]
	if ins_c(i) != 0 {
		v := f[1]
		if u64(v) & m != 0 {
			r[ins_a(i)] = FALSE
			return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
		}
		if as_cell(v).kind != .Proxy {
			r[ins_a(i)] = from_bool(as_cell(v).kind == .Array)
			return #must_tail next(i, pc[1:], r, d, vm, k, t, m, acc, prev)
		}
	}
	return #must_tail op_call_native(i, pc, r, d, vm, k, t, m, acc, prev)
}

op_call_intrinsic :: #force_no_inline proc "preserve/none" (i: Ins, pc: [^]Ins, r: [^]Value, d: Dispatch, vm: ^VM, k: [^]Value, t: u64, m: u64, acc: f64, prev: Value) -> Value {
	fn := (^Native_Function)(uintptr(r[ins_b(i)]))
	return #must_tail vm_region(vm).intrinsics[fn.intrinsic](i, pc, r, d, vm, k, t, m, acc, prev)
}

@(private = "file")
Intrinsic_Site :: struct { holder: Proto, on_ctor: bool, name: string, id: Intrinsic }

@(private = "file", rodata)
intrinsic_sites := [?]Intrinsic_Site{
	{.Function, false, "call", .Fn_Call}, {.Function, false, "apply", .Fn_Apply},
	{.Array, false, "push", .Array_Push}, {.Array, false, "pop", .Array_Pop}, {.Array, true, "isArray", .Array_Is_Array},
	{.Array, false, "forEach", .Array_For_Each}, {.Array, false, "map", .Array_Map}, {.Array, false, "filter", .Array_Filter},
	{.Array, false, "some", .Array_Some}, {.Array, false, "every", .Array_Every}, {.Array, false, "find", .Array_Find},
	{.Array, false, "findIndex", .Array_Find_Index}, {.Array, false, "reduce", .Array_Reduce},
	{.String, false, "charCodeAt", .Char_Code_At}, {.String, false, "codePointAt", .Code_Point_At},
	{.String, false, "charAt", .Char_At}, {.String, true, "fromCharCode", .From_Char_Code},
	{.RegExp, false, "exec", .Regexp_Exec}, {.RegExp, false, "test", .Regexp_Test}, {.String, false, "match", .String_Match},
	{.Map, false, "get", .Map_Get}, {.Map, false, "has", .Map_Has}, {.Map, false, "set", .Map_Set}, {.Map, false, "delete", .Map_Delete},
	{.Set, false, "has", .Set_Has}, {.Set, false, "add", .Set_Add}, {.Set, false, "delete", .Set_Delete},
	{.Weak_Map, false, "get", .Weak_Map_Get}, {.Weak_Map, false, "has", .Weak_Map_Has}, {.Weak_Set, false, "has", .Weak_Set_Has},
}

intrinsics_init :: proc(vm: ^VM) {
	h := &vm_region(vm).intrinsics
	for &x in h { x = op_call_native }
	h[.Generator_Next] = op_gen_call
	h[.Math_Floor] = round_with(.Math_Floor)
	h[.Math_Ceil] = round_with(.Math_Ceil)
	h[.Math_Trunc] = round_with(.Math_Trunc)
	h[.Math_Sqrt] = math_sqrt_fast
	h[.Math_Abs] = math_abs_fast
	h[.Math_Imul] = math_imul_fast
	h[.Math_Max] = extremum_with(true)
	h[.Math_Min] = extremum_with(false)
	h[.Array_Push] = array_push_fast
	h[.Array_Pop] = array_pop_fast
	h[.Array_Is_Array] = is_array_fast
	h[.Char_Code_At] = char_code_at_fast
	h[.Code_Point_At] = code_point_at_fast
	h[.Char_At] = char_at_fast
	h[.From_Char_Code] = from_char_code_fast
	collection_intrinsics(h)
	loop_intrinsics(h)
	forward_intrinsics(h)
	regexp_intrinsics(h)
}

intrinsics_mark :: proc "contextless" (vm: ^VM, o: ^Object) {
	for s in intrinsic_sites {
		if o != (s.on_ctor ? vm.ctors[s.holder] : vm.protos[s.holder]) { continue }
		if p, _, found := slot_find(vm, o, atom(vm, s.name)); found { (^Native_Function)(uintptr(p^)).intrinsic = s.id }
	}
}
