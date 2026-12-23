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
at_a :: #force_inline proc "contextless" (i: Ins, pc: [^]Ins) -> u64 {
	when ODIN_ARCH == .amd64 { return u64((^u16)(uintptr(pc) - 6)^) } else { return ins_a(i) }
}
at_x :: #force_inline proc "contextless" (i: Ins, pc: [^]Ins) -> u8 {
	when ODIN_ARCH == .amd64 { return (^u8)(uintptr(pc) - 7)^ } else { return ins_x(i) }
}
at_bc :: #force_inline proc "contextless" (i: Ins, pc: [^]Ins) -> u64 {
	when ODIN_ARCH == .amd64 { return u64((^u32)(uintptr(pc) - 4)^) } else { return u64(i) >> 32 }
}
at_b :: #force_inline proc "contextless" (i: Ins, pc: [^]Ins) -> u64 {
	when ODIN_ARCH == .amd64 { return u64((^u16)(uintptr(pc) - 4)^) } else { return ins_b(i) }
}
at_c :: #force_inline proc "contextless" (i: Ins, pc: [^]Ins) -> u64 {
	when ODIN_ARCH == .amd64 { return u64((^u16)(uintptr(pc) - 2)^) } else { return ins_c(i) }
}
at_sb :: #force_inline proc "contextless" (i: Ins, pc: [^]Ins) -> int { return int(i16(u16(at_b(i, pc)))) }
at_sc :: #force_inline proc "contextless" (i: Ins, pc: [^]Ins) -> int { return int(i16(u16(at_c(i, pc)))) }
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
	Neg, Plus, BitNot, Not, Inc, Dec, PostStep, Typeof, ToKey, ToStr,
	Concat,

	Lt, Le, Gt, Ge, Eq, Ne, SEq, SNe, InstanceOf, In,

	Jmp,
	JTrue, JFalse, JNullish, JNotNullish, JIs, JIsNot,
	JLt, JLe, JGt, JGe, JNLt, JNLe, JNGt, JNGe,
	JEq, JNe, JSEq, JSNe,
	JLtI, JLeI, JGtI, JGeI, JNLtI, JNLeI, JNGtI, JNGeI, JSEqI, JSNeI,
	JLtK, JLeK, JGtK, JGeK, JNLtK, JNLeK, JNGtK, JNGeK, JSEqK, JSNeK,
	JTypeof, JNTypeof,
	JIterPristine,
	Switch,
	Tier,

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
	LoadBody,

	UsingOpen, UsingAdd, UsingFail, UsingStep,

	Exit, Resume,
	GetPropInline, GetPropOOL, GetPropProto, GetPropPoly, GetPropMega, GetPropPrim, GetPropGetter,
	SetPropInline, SetPropOOL, SetPropAdd, SetPropPoly, SetPropSetter,
	GetGlobalBox, SetGlobalBox, GetGlobalConst,
	GetModBox, SetModBox,
	IterResult, LoopStep,
	GetElemI8, GetElemU8, GetElemI16, GetElemU16, GetElemI32, GetElemU32, GetElemF16, GetElemF32, GetElemF64,
	SetElemU8, SetElemU8C, SetElemU16, SetElemU32, SetElemF16, SetElemF32, SetElemF64,
	AddL, SubL, MulL, DivL, AddR, SubR, MulR, DivR, AddLK, SubLK, MulLK, DivLK, KSubR, KDivR,
	MovGetProp, MovCall, MovCallThis, IncJLt, IncJLe, IncJLtI, IncJLeI, IncJLtK, IncJLeK, IncLengthJLt, MulAdd,
	Q_LAST,
}

COPIES :: #config(DAY_COPIES, 4 when ODIN_ARCH == .arm64 else 1)
HANDLERS :: 256 * COPIES

copied :: #force_inline proc "contextless" (op: Op) -> bool {
	#partial switch op { case .Mov, .LoadK, .LoadInt, .Add, .Sub, .Mul, .AddI, .SubI, .BitAndI, .GetElem: return true }
	return false
}

fills_register :: #force_inline proc "contextless" (op: Op) -> bool {
	#partial switch op { case .GetBox, .GetUp, .GetUpVal, .GetGlobal, .GetProp: return true }
	return false
}

op_words :: #force_inline proc "contextless" (op: Op) -> int { return int(extra_words[op]) }

@(rodata)
extra_words := #partial [Op]u8{
	.GetProp = 2, .GetLength = 2, .SetProp = 2, .DefField = 2, .GetPriv = 2, .SetPriv = 2, .InstanceOf = 2, .GetPropInline = 2, .GetPropOOL = 2, .GetPropProto = 2, .GetPropPoly = 2, .GetPropMega = 2, .GetPropPrim = 2, .GetPropGetter = 2, .SetPropInline = 2, .SetPropOOL = 2, .SetPropAdd = 2, .SetPropPoly = 2, .SetPropSetter = 2,
	.GetGlobal = 1, .SetGlobal = 1, .GetGlobalBox = 1, .SetGlobalBox = 1, .GetGlobalConst = 1, .Call = 1, .CallThis = 1, .CallSpread = 1, .CallEval = 1, .New = 1, .NewSpread = 1, .SuperCall = 1, .SuperCallSpread = 1,
}

TDZ_NAMED :: 4
MAY_BE_EMPTY :: 8
OBJECT_CAP_HINT :: 32

Operand :: enum u8 { None, Num, Imm, Jump, Reg, In, Maybe, Boxed, Out, Const, Number, Name, Text, Label, Cell, Pair, Up_Box, Up_Value }
Constant :: enum u8 { Primitive, Hole, Int, Double, Atom, String, BigInt, RegExp, Template_Site, Object_Template, Jump_Table, Globals, Eval_Scope, Module, Module_Name }
Operands :: struct { a, b, c: Operand, wide: bool }

@(rodata)
operands := #partial [Op]Operands{
	.Mov = {a = .Reg, b = .Maybe},
	.LoadK = {a = .Out, b = .Const, wide = true},
	.LoadInt = {a = .Out, b = .Num, wide = true},
	.LoadPrim = {a = .Reg, b = .Num},
	.LoadCallee = {a = .Out}, .ImportMeta = {a = .Out}, .Catch = {a = .Out}, .NewTarget = {a = .Out},
	.NewBox = {a = .Reg, b = .Maybe},
	.GetBox = {a = .Reg, b = .Boxed, c = .Label}, .SetBox = {a = .Boxed, b = .Maybe, c = .Label},
	.GetUp = {a = .Reg, b = .Up_Box, c = .Label}, .SetUp = {a = .Up_Box, b = .In, c = .Label}, .GetUpVal = {a = .Out, b = .Up_Value},
	.CheckTDZ = {a = .Reg, c = .Label},
	.GetGlobal = {a = .Out, b = .Name, wide = true}, .DelGlobal = {a = .Out, b = .Name, wide = true}, .SetGlobal = {a = .In, b = .Name, wide = true},
	.DeclGlobals = {b = .Cell, wide = true},
	.GetMod = {a = .Out, b = .Pair, wide = true}, .SetMod = {a = .In, b = .Pair, wide = true},
	.Add ..= .UShr = {a = .Out, b = .In, c = .In}, .Lt ..= .In = {a = .Out, b = .In, c = .In}, .AddL ..= .DivR = {a = .Out, b = .In, c = .In}, .MulAdd = {a = .Out, b = .In, c = .In},
	.AddI ..= .UShrI = {a = .Out, b = .In, c = .Imm}, .GetElemI = {a = .Out, b = .In, c = .Imm},
	.AddK ..= .MulK = {a = .Out, b = .In, c = .Const}, .ScaleK = {a = .Out, b = .In, c = .Number}, .DivK ..= .KDiv = {a = .Out, b = .In, c = .Const},
	.AddLK ..= .KDivR = {a = .Out, b = .In, c = .Number},
	.Neg ..= .Dec = {a = .Out, b = .In}, .Typeof ..= .ToStr = {a = .Out, b = .In}, .PostStep = {a = .Out, b = .In, c = .Reg}, .ToObject = {a = .Out, b = .In}, .SuperCtor = {a = .Out, b = .In}, .Await = {a = .Out, b = .In}, .GetLength = {a = .Out, b = .In, c = .Name}, .IncJLt ..= .IncLengthJLt = {a = .Out, b = .In},
	.MovGetProp ..= .MovCallThis = {a = .Reg, b = .Maybe},
	.Concat = {a = .Reg, b = .Reg, c = .Num}, .NewArray = {a = .Reg, b = .Reg, c = .Num}, .ArrayPush = {a = .Reg, b = .Reg, c = .Num}, .RestProps = {a = .Out, b = .In, c = .Num},
	.Jmp = {b = .Jump, wide = true}, .JIterPristine = {b = .Jump, wide = true},
	.JTrue ..= .JIsNot = {a = .In, b = .Jump, wide = true},
	.JLt ..= .JSNe = {a = .In, b = .In, c = .Jump},
	.JLtI ..= .JSNeI = {a = .In, b = .Imm, c = .Jump},
	.JLtK ..= .JSNeK = {a = .In, b = .Const, c = .Jump},
	.JTypeof ..= .JNTypeof = {a = .In, b = .Num, c = .Jump},
	.Switch = {a = .In, b = .Cell, wide = true},
	.GetProp = {a = .Out, b = .In, c = .Name}, .DelProp = {a = .Out, b = .In, c = .Name}, .GetDyn = {a = .Out, b = .In, c = .Name},
	.SetProp = {a = .In, b = .In, c = .Name}, .DefField = {a = .In, b = .In, c = .Name}, .SetDyn = {a = .In, b = .In, c = .Name},
	.GetElem = {a = .Out, b = .In, c = .In}, .DelElem = {a = .Out, b = .In, c = .In}, .GetPriv = {a = .Out, b = .In, c = .In}, .InPriv = {a = .Out, b = .In, c = .In}, .ImportCall = {a = .Out, b = .In, c = .In},
	.SetElem = {a = .In, b = .In, c = .In}, .SetPriv = {a = .In, b = .In, c = .In}, .DefPriv = {a = .In, b = .In, c = .In}, .DefElem = {a = .In, b = .In, c = .In}, .DefMethod = {a = .In, b = .In, c = .In}, .SetSuper = {a = .In, b = .In, c = .In},
	.SetElemI = {a = .In, b = .Num, c = .In},
	.GetSuper = {a = .Reg, b = .Reg, c = .Reg},
	.SetProto = {a = .In, b = .In}, .SetFnName = {a = .In, b = .In}, .SetHome = {a = .In, b = .In}, .CopyProps = {a = .In, b = .In}, .ArraySpread = {a = .Reg, b = .In},
	.NewPrivName = {a = .Out, b = .Name, wide = true},
	.NewObject = {a = .Out, b = .Num, c = .Num}, .NewObjectLit = {a = .Out, b = .Reg, c = .Cell}, .NewArrayK = {a = .Reg, b = .Num, c = .Num},
	.NewRegExp = {a = .Out, b = .Cell, wide = true}, .TemplateObj = {a = .Out, b = .Cell, wide = true},
	.Closure = {a = .Out, b = .Num, wide = true}, .NewClass = {a = .Reg, b = .Maybe, c = .Num},
	.CreateArgs = {a = .Out}, .CreateRest = {a = .Out, b = .Num, c = .Num}, .SuperForward = {a = .Reg},
	.Call ..= .SuperCallSpread = {a = .Reg, b = .Reg, c = .Num}, .CallEval = {a = .Reg, b = .Reg, c = .Num},
	.NewResult = {a = .Reg, b = .Reg}, .CtorReturn = {a = .In, b = .Maybe}, .Return = {a = .In}, .Throw = {a = .In}, .GenReturn = {a = .In},
	.GetIter = {a = .Reg, b = .In}, .IterNext = {a = .Reg, b = .Reg, c = .Jump}, .IterClose = {a = .Reg}, .IterRest = {a = .Out, b = .Reg},
	.ForInPrep = {a = .Reg, b = .In}, .ForInNext = {a = .Reg, b = .Reg, c = .Jump},
	.ThrowErr = {a = .Num, b = .Text, wide = true}, .Check = {a = .Reg},
	.Yield = {a = .Out, b = .In, c = .Jump},
	.JNoDyn = {a = .In, b = .Name, c = .Jump},
	.UsingOpen = {a = .Reg}, .UsingAdd = {a = .Reg, b = .In}, .UsingFail = {a = .Reg, b = .In}, .UsingStep = {a = .Reg, b = .Reg, c = .Jump},
}

Handler :: struct { start, end, target, live: u32 }
Upval_Desc :: struct { from_parent_reg: bool, using flags: bit_field u8 { last: bool | 1, boxed: bool | 1 }, index: u16 }
Code_Flag :: enum u16 { Strict, Arrow, Method, Generator, Async, Class_Ctor, Derived, Module, Eval, No_Construct, Uses_New_Target, Lazy }
Type_Code :: enum u8 { Undefined, Object, Boolean, Number, String, Symbol, BigInt, Function }
Check_Kind :: enum u8 { Iter_Result, Coercible, Unbound_This }
Error_Kind :: enum u8 { Type, Reference, Syntax, Range }
Object_Template :: struct { using cell: Cell, shape_id: Shape_Id, n: u32, head: u64, keys: [^]Key }
Jump_Table :: struct { using cell: Cell, lo, n: i32, off: [^]i32 }
Template_Site :: struct { using cell: Cell, n, first: u32 }
Global_Decls :: struct { using cell: Cell, deletable: bool, lets, consts, vars, annex_b, funcs: []Key }

Code :: struct {
	using cell: Cell,
	start:    [^]Ins,
	k:        [^]Value,
	entry:    u64,
	nregs:    u32,
	nparams:  u16,
	n_upvals: u16,
	cflags:   bit_set[Code_Flag; u16],
	length:   u16,
	hot:      u32,
	closure_header: u64,
	ins:      [^]Ins,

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
	body: u32,
}
Source :: struct { name, text, referrer: string, module: ^Module, lines: []u32, image: []u8, refs: int, owned, named: bool, how: bit_set[Image_Load; u8] }
