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

FRAME_SLOTS :: 4

Op :: enum u8 {
	Nop,

	Mov,
	LoadK,
	LoadInt,
	LoadPrim,
	LoadThis,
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
	DeclGlobals,

	Add, Sub, Mul, Div, Mod, Exp,
	BitAnd, BitOr, BitXor, Shl, Shr, UShr,
	AddI, SubI, MulI, ModI, BitAndI, BitOrI, BitXorI, ShlI, ShrI, UShrI,
	AddK, SubK, MulK, DivK, KSub, KDiv,
	Neg, Plus, BitNot, Not, Inc, Dec, ToNumeric, Typeof, ToKey, ToStr,
	Concat,

	Lt, Le, Gt, Ge, Eq, Ne, SEq, SNe, InstanceOf, In,

	Jmp,
	JTrue, JFalse, JNullish, JNotNullish, JUndef, JNotUndef,
	JLt, JLe, JGt, JGe, JNLt, JNLe, JNGt, JNGe,
	JEq, JNe, JSEq, JSNe,
	JLtI, JLeI, JGtI, JGeI, JNLtI, JNLeI, JNGtI, JNGeI, JSEqI, JSNeI,
	JSEqK, JSNeK,
	Switch,
	LoopHint,

	GetProp,
	GetLength,
	SetProp,
	GetElem,
	SetElem,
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
	NewArray,
	ArrayPush,
	ArraySpread,
	NewRegExp,
	TemplateObj,
	Closure,
	NewClass,
	InitFields,
	CreateArgs,
	CreateRest,

	Call,
	CallSpread,
	New,
	NewSpread,
	SuperCall,
	SuperCallSpread,
	SuperCtor,
	CallEval,
	CreateThis,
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

	GenStart,
	Yield,

	Await,
	AsyncReturn,

	GetDyn, SetDyn, DelDyn, TypeofDyn, CallDyn, PushWith,

	ImportCall,
	ImportMeta,
	Debugger,
	Wide,

	Exit,
	GetPropInline, GetPropOOL, GetPropProto, GetPropPoly, GetPropMega, GetPropPrim,
	SetPropInline, SetPropOOL, SetPropAdd, SetPropPoly,
	GetGlobalBox, SetGlobalBox,
	Q_LAST,
}

op_words :: proc "contextless" (op: Op) -> int {
	#partial switch op {
	case .GetProp, .GetLength, .SetProp, .DefField,
	     .GetPropInline, .GetPropOOL, .GetPropProto, .GetPropPoly, .GetPropMega, .GetPropPrim,
	     .SetPropInline, .SetPropOOL, .SetPropAdd, .SetPropPoly: return 2
	case .GetGlobal, .SetGlobal, .GetGlobalBox, .SetGlobalBox, .CallEval: return 1
	}
	return 0
}

Handler :: struct { start, end, target: u32 }
Upval_Desc :: struct { from_parent_reg: bool, index: u16 }
Line_Entry :: struct { pc: u32, pos: u32 }
Code_Flag :: enum u16 { Strict, Arrow, Method, Generator, Async, Class_Ctor, Derived, Uses_Args, Uses_This, Has_Fields, Module, Eval, No_Construct }
Object_Template :: struct { using cell: Cell, shape_id: Shape_Id, n: u32, keys: [^]Key }
Jump_Table :: struct { using cell: Cell, lo, n: i32, off: [^]i32 }
Global_Decls :: struct { using cell: Cell, lets, consts, vars, funcs: []Key }

Code :: struct {
	using cell: Cell,
	ins:      [^]Ins,
	k:        [^]Value,
	nregs:    u32,
	nparams:  u16,
	n_upvals: u16,
	cflags:   bit_set[Code_Flag; u16],
	length:   u16,
	hot:      u32,
	jit:      rawptr,

	name:     ^String,
	n_ins, n_k: u32,
	inner:    []^Code,
	upvals:   []Upval_Desc,
	handlers: []Handler,
	lines:    []Line_Entry,
	source:   ^Source,
	pos, end: u32,
	fields:   ^Code,
	ctor_inline_hint: u8,
}
Source :: struct { name: string, text: string  }
