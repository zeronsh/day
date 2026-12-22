package day

Ins :: distinct u64

ins_op :: #force_inline proc "contextless" (i: Ins) -> Op  { return Op(u8(i)) }
ins_x  :: #force_inline proc "contextless" (i: Ins) -> u8  { return u8(i >> 8) }
ins_a  :: #force_inline proc "contextless" (i: Ins) -> u64 { return u64(i >> 16) & 0xffff }
ins_b  :: #force_inline proc "contextless" (i: Ins) -> u64 { return u64(i >> 32) & 0xffff }
ins_c  :: #force_inline proc "contextless" (i: Ins) -> u64 { return u64(i >> 48) }
ins_sb :: #force_inline proc "contextless" (i: Ins) -> int { return int(i16(u16(i >> 32))) }
ins_sc :: #force_inline proc "contextless" (i: Ins) -> int { return int(i64(i) >> 48) }
ins_bc :: #force_inline proc "contextless" (i: Ins) -> int { return int(i64(i) >> 32) }
mk_ins :: #force_inline proc "contextless" (op: Op, a: int = 0, b: int = 0, c: int = 0, x: int = 0) -> Ins {
	return Ins(u64(u8(op)) | u64(u8(x)) << 8 | u64(u16(a)) << 16 | u64(u16(b)) << 32 | u64(u16(c)) << 48)
}
mk_ins_bc :: #force_inline proc "contextless" (op: Op, a: int, bc: int, x: int = 0) -> Ins {
	return Ins(u64(u8(op)) | u64(u8(x)) << 8 | u64(u16(a)) << 16 | u64(u32(i32(bc))) << 32)
}

FRAME_SLOTS :: 5
THIS_SLOT :: 4
F_CALLEE :: -4
F_RET :: -3
F_BASE :: -2
F_OWNER :: -5
F_LINK_PC :: -6
F_LINK_BASE :: -7
F_ROOT :: -8

Op :: enum u8 {
	Nop,

	Mov,
	LoadK,
	LoadInt,
	LoadPrim,
	ThisSloppy,
	LoadCallee,

	NewBox,
	GetBox,
	SetBox,
	GetUp,
	SetUp,
	GetUpVal,
	CheckTDZ,
	GetGlobal,
	SetGlobal,
	DelGlobal,
	DeclGlobals,
	GetMod, SetMod,

	Add, Sub, Mul, Div, Mod, Exp,
	BitAnd, BitOr, BitXor, Shl, Shr, UShr,
	AddI, SubI, MulI, ModI, BitAndI, BitOrI, BitXorI, ShlI, ShrI, UShrI,
	AddK, SubK, MulK, ScaleK, DivK, ModK, BitAndK, KSub, KDiv,
	Neg, Plus, BitNot, Not, Inc, Dec, ToNumeric, Typeof, ToKey, ToStr,
	Concat,

	Lt, Le, Gt, Ge, Eq, Ne, SEq, SNe, InstanceOf, In,

	Jmp,
	JTrue, JFalse, JNullish, JNotNullish, JUndef, JNotUndef,
	JLt, JLe, JGt, JGe, JNLt, JNLe, JNGt, JNGe,
	JEq, JNe, JSEq, JSNe,
	JLtI, JLeI, JGtI, JGeI, JNLtI, JNLeI, JNGtI, JNGeI, JSEqI, JSNeI,
	JLtK, JLeK, JGtK, JGeK, JNLtK, JNLeK, JNGtK, JNGeK, JSEqK, JSNeK,
	JTypeof, JNTypeof,
	JIterPristine,
	Switch,
	LoopHint,

	GetProp,
	GetLength,
	SetProp,
	GetElem, GetElemI,
	SetElem, SetElemI,
	DelProp, DelElem,
	GetSuper, SetSuper,
	DefField,
	DefElem,
	DefMethod,
	SetProto,
	SetFnName,
	SetHome,
	CopyProps,
	RestProps,
	NewPrivName,
	GetPriv, SetPriv, DefPriv, InPriv,

	NewObject,
	NewObjectLit,
	NewArray, NewArrayK,
	ArrayPush,
	ArraySpread,
	NewRegExp,
	TemplateObj,
	Closure,
	NewClass,
	CreateArgs,
	CreateRest,

	Call, CallThis,
	CallSpread,
	New,
	NewSpread,
	SuperCall,
	SuperCallSpread,
	NewResult,
	SuperCtor, SuperForward,
	CallEval,
	NewTarget,
	CtorReturn,
	Return, ReturnUndef,

	GetIter,
	IterNext,
	IterClose,
	IterRest,
	ForInPrep,
	ForInNext,

	Throw, Catch,
	ThrowErr,
	Check,

	GenStart,
	Yield,
	Await,
	GenReturn,

	ToObject, JNoDyn, GetDyn, SetDyn,

	ImportCall,
	ImportMeta,
	Debugger,

	UsingOpen, UsingAdd, UsingFail, UsingStep,

	Exit, Resume,
	GetPropInline, GetPropOOL, GetPropProto, GetPropPoly, GetPropMega, GetPropPrim, GetPropGetter,
	SetPropInline, SetPropOOL, SetPropAdd, SetPropPoly, SetPropSetter,
	GetGlobalBox, SetGlobalBox, GetGlobalConst,
	GetModBox, SetModBox,
	IterResult,
	GetElemI8, GetElemU8, GetElemI16, GetElemU16, GetElemI32, GetElemU32, GetElemF16, GetElemF32, GetElemF64,
	SetElemU8, SetElemU8C, SetElemU16, SetElemU32, SetElemF16, SetElemF32, SetElemF64,
	AddL, SubL, MulL, DivL, AddR, SubR, MulR, DivR, AddLK, SubLK, MulLK, DivLK, KSubR, KDivR,
	MovGetProp, MovCall, MovCallThis, IncJLt, IncJLe, IncJLtI, IncJLeI, IncJLtK, IncJLeK, IncLengthJLt, MulAdd,
	Q_LAST,
}

op_words :: proc "contextless" (op: Op) -> int {
	#partial switch op {
	case .GetProp, .GetLength, .SetProp, .DefField, .GetPriv, .SetPriv, .InstanceOf,
	     .GetPropInline, .GetPropOOL, .GetPropProto, .GetPropPoly, .GetPropMega, .GetPropPrim, .GetPropGetter,
	     .SetPropInline, .SetPropOOL, .SetPropAdd, .SetPropPoly, .SetPropSetter: return 2
	case .GetGlobal, .SetGlobal, .GetGlobalBox, .SetGlobalBox, .GetGlobalConst,
	     .Call, .CallThis, .CallSpread, .CallEval, .New, .NewSpread, .SuperCall, .SuperCallSpread: return 1
	}
	return 0
}

Handler :: struct { start, end, target, live: u32 }
Upval_Desc :: struct { from_parent_reg, last: bool, index: u16 }
Code_Flag :: enum u16 { Strict, Arrow, Method, Generator, Async, Class_Ctor, Derived, Module, Eval, No_Construct, Uses_New_Target }
Type_Code :: enum u8 { Undefined, Object, Boolean, Number, String, Symbol, BigInt, Function }
Check_Kind :: enum u8 { Iter_Result, Coercible, Unbound_This }
Error_Kind :: enum u8 { Type, Reference, Syntax, Range }
Object_Template :: struct { using cell: Cell, shape_id: Shape_Id, n: u32, keys: [^]Key }
Jump_Table :: struct { using cell: Cell, lo, n: i32, off: [^]i32 }
Template_Site :: struct { using cell: Cell, n, first: u32 }
Global_Decls :: struct { using cell: Cell, deletable: bool, lets, consts, vars, annex_b, funcs: []Key }

Code :: struct {
	using cell: Cell,
	ins:      [^]Ins,
	k:        [^]Value,
	entry:    u64,
	nregs:    u32,
	nparams:  u16,
	n_upvals: u16,
	cflags:   bit_set[Code_Flag; u16],
	length:   u16,
	hot:      u32,
	closure_header: u64,
	instance: Instance_Cache,
	jit:      rawptr,

	name:     ^String,
	n_ins, n_k: u32,
	block:    rawptr,
	inner:    []^Code,
	upvals:   []Upval_Desc,
	handlers: []Handler,
	lines:    []u8,
	source:   ^Source,
	pos, end: u32,
	ctor_inline_hint: u8,
}
Source :: struct { name, text, referrer: string, module: ^Module, lines: []u32, refs: int, owned, named: bool }
