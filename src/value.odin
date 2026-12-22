package day


// NaN-boxed 64-bit value.
//   pointer (cell) 0x0000_pppp_pppp_pppp   dereferenceable with no unmasking
//   double         bits + 2^49             0x0002.. ..= 0xfffd..
//   int32          0xfffe_0000_xxxx_xxxx   both-int test: (a & b) >= TAG_INT
// Invariant: a number that fits int32 (and is not -0) MAY be stored as double, but
// anything produced by from_f64 is normalised to int. NaNs must be canonical.
Value :: distinct u64

TAG_INT       :: u64(0xfffe_0000_0000_0000)
DOUBLE_OFFSET :: u64(0x0002_0000_0000_0000)
NOT_CELL_MASK :: TAG_INT | 0x2

EMPTY     :: Value(0x00) // array hole / TDZ / "absent". Never visible to JS.
NULL      :: Value(0x02)
FALSE     :: Value(0x06)
TRUE      :: Value(0x07)
UNDEFINED :: Value(0x0a)
EXC       :: Value(0x12) // returned together with ok=false; exception is in vm.exception

is_int    :: #force_inline proc "contextless" (v: Value) -> bool { return u64(v) >= TAG_INT }
is_number :: #force_inline proc "contextless" (v: Value) -> bool { return u64(v) & TAG_INT != 0 }
is_double :: #force_inline proc "contextless" (v: Value) -> bool { return is_number(v) && !is_int(v) }
is_cell   :: #force_inline proc "contextless" (v: Value) -> bool { return u64(v) & NOT_CELL_MASK == 0 && v != EMPTY }
is_nullish :: #force_inline proc "contextless" (v: Value) -> bool { return u64(v) & ~u64(8) == 2 }
is_undefined :: #force_inline proc "contextless" (v: Value) -> bool { return v == UNDEFINED }
is_bool   :: #force_inline proc "contextless" (v: Value) -> bool { return u64(v) & ~u64(1) == 6 }
both_int  :: #force_inline proc "contextless" (a, b: Value) -> bool { return u64(a) & u64(b) >= TAG_INT }

as_int    :: #force_inline proc "contextless" (v: Value) -> i32 { return i32(u32(v)) }
as_double :: #force_inline proc "contextless" (v: Value) -> f64 { return transmute(f64)(u64(v) - DOUBLE_OFFSET) }
as_num    :: #force_inline proc "contextless" (v: Value) -> f64 { return is_int(v) ? f64(as_int(v)) : as_double(v) }
as_cell   :: #force_inline proc "contextless" (v: Value) -> ^Cell { return (^Cell)(uintptr(v)) }

from_int  :: #force_inline proc "contextless" (i: i32) -> Value { return Value(TAG_INT | u64(u32(i))) }
from_bool :: #force_inline proc "contextless" (b: bool) -> Value { return Value(6 | u64(b)) }
from_cell :: #force_inline proc "contextless" (p: rawptr) -> Value { return Value(uintptr(p)) }
// No int normalisation; caller guarantees f is not a non-canonical NaN.
box_double :: #force_inline proc "contextless" (f: f64) -> Value { return Value(transmute(u64)f + DOUBLE_OFFSET) }
from_f64 :: #force_inline proc "contextless" (f: f64) -> Value {
	i := fast_f64_to_i32(f)
	if f64(i) == f && !(i == 0 && transmute(u64)f != 0) { return from_int(i) }
	if f != f { return box_double(transmute(f64)u64(0x7ff8_0000_0000_0000)) }
	return box_double(f)
}
from_i64 :: #force_inline proc "contextless" (i: i64) -> Value { return i == i64(i32(i)) ? from_int(i32(i)) : box_double(f64(i)) }

@(private) fast_f64_to_i32 :: #force_inline proc "contextless" (f: f64) -> i32 {
	if f >= -2147483648.0 && f <= 2147483647.0 { return i32(f) }
	return 0
}

cell_kind :: #force_inline proc "contextless" (v: Value) -> Kind { return as_cell(v).kind }
is_object :: #force_inline proc "contextless" (v: Value) -> bool { return is_cell(v) && cell_kind(v) >= .Object }
is_string :: #force_inline proc "contextless" (v: Value) -> bool { return is_cell(v) && cell_kind(v) == .String }
is_symbol :: #force_inline proc "contextless" (v: Value) -> bool { return is_cell(v) && cell_kind(v) == .Symbol }
is_bigint :: #force_inline proc "contextless" (v: Value) -> bool { return is_cell(v) && cell_kind(v) == .BigInt }
is_kind   :: #force_inline proc "contextless" (v: Value, k: Kind) -> bool { return is_cell(v) && cell_kind(v) == k }
is_callable :: #force_inline proc "contextless" (v: Value) -> bool { return is_object(v) && .Callable in as_cell(v).flags }

as_object :: #force_inline proc "contextless" (v: Value) -> ^Object { return (^Object)(uintptr(v)) }
as_string :: #force_inline proc "contextless" (v: Value) -> ^String { return (^String)(uintptr(v)) }
