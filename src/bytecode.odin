package day

// 64-bit instruction word:   op:8 | x:8 | a:16 | b:16 | c:16     (op in the low byte)
// Registers are base-relative Value slots. Some instructions are followed by inline-cache words
// living in the stream itself (counts in op_words). `off` is a signed word offset relative to
// the word AFTER the whole instruction. Handler prologue has already advanced pc past word 0.
Ins :: distinct u64

ins_op :: #force_inline proc "contextless" (i: Ins) -> Op  { return Op(u8(i)) }
ins_x  :: #force_inline proc "contextless" (i: Ins) -> u8  { return u8(i >> 8) }
ins_a  :: #force_inline proc "contextless" (i: Ins) -> u64 { return u64(i >> 16) & 0xffff }
ins_b  :: #force_inline proc "contextless" (i: Ins) -> u64 { return u64(i >> 32) & 0xffff }
ins_c  :: #force_inline proc "contextless" (i: Ins) -> u64 { return u64(i >> 48) }
ins_sb :: #force_inline proc "contextless" (i: Ins) -> int { return int(i16(u16(i >> 32))) }
ins_sc :: #force_inline proc "contextless" (i: Ins) -> int { return int(i64(i) >> 48) }
ins_bc :: #force_inline proc "contextless" (i: Ins) -> int { return int(i64(i) >> 32) } // signed 32-bit
mk_ins :: #force_inline proc "contextless" (op: Op, a: int = 0, b: int = 0, c: int = 0, x: int = 0) -> Ins {
	return Ins(u64(u8(op)) | u64(u8(x)) << 8 | u64(u16(a)) << 16 | u64(u16(b)) << 32 | u64(u16(c)) << 48)
}
mk_ins_bc :: #force_inline proc "contextless" (op: Op, a: int, bc: int, x: int = 0) -> Ins {
	return Ins(u64(u8(op)) | u64(u8(x)) << 8 | u64(u16(a)) << 16 | u64(u32(i32(bc))) << 32)
}

// Frame. The caller builds the callee frame at R[f..] at the top of its own window; arguments
// become the callee's first registers with no copying.
//   R[f+0] callee   R[f+1] saved return pc   R[f+2] callee's const table   R[f+3] this   R[f+4..] args
// Callee base = &R[f+4], so in the callee: base[-1]=this, [-2]=k, [-3]=ret pc, [-4]=callee.
// Return reads the call instruction at retpc[-1] to recover `f` (b) and the destination (a).
// For New, `this` initially carries new.target; CreateThis replaces it.
FRAME_SLOTS :: 4

// Notation: R[] register, K[] constant, U[] upvalue. "+n" = n extra words follow.
Op :: enum u8 {
	Nop,
	// --- loads / moves
	Mov,          // R[a] = R[b]
	LoadK,        // R[a] = K[c]
	LoadInt,      // R[a] = int(bc)
	LoadPrim,     // R[a] = Value(b)   undefined/null/true/false/EMPTY
	LoadThis,     // R[a] = this (base[-1]); EMPTY => ReferenceError (derived ctor before super)
	ThisSloppy,   // coerce base[-1] for sloppy functions (undefined->global, primitive->object). Prologue.
	LoadCallee,   // R[a] = base[-4]
	// --- variables. Captured+mutated variables live in a Box held in a register; captured
	// never-reassigned variables that are initialised before closure creation are captured by value.
	NewBox,       // R[a] = Box{R[b]}
	GetBox,       // R[a] = R[b].box                 x=1: throw ReferenceError(K[c]) if EMPTY
	SetBox,       // R[a].box = R[b]                 x=1: TDZ check first
	GetUp,        // R[a] = U[b].box                 x=1: TDZ check, name K[c]
	SetUp,        // U[a].box = R[b]                 x=1: TDZ check, name K[c]
	GetUpVal,     // R[a] = U[b]                     by-value capture, or the raw Box
	CheckTDZ,     // if R[a] is EMPTY throw ReferenceError(K[c])
	GetGlobal,    // R[a] = global K[c]   +1 (cached ^Box)   x=1: undefined instead of ReferenceError (typeof)
	SetGlobal,    // global K[c] = R[a]   +1 (cached ^Box)   x bit0 strict, bit1 = initialise lexical
	DeclGlobals,  // run GlobalDeclarationInstantiation with descriptor K[c]
	// --- arithmetic. RR: R[a]=R[b] op R[c].  RK: R[c] is K[c] (a number).  RI: c is a signed imm16 int.
	Add, Sub, Mul, Div, Mod, Exp,
	BitAnd, BitOr, BitXor, Shl, Shr, UShr,
	AddI, SubI, MulI, ModI, BitAndI, BitOrI, BitXorI, ShlI, ShrI, UShrI,
	AddK, SubK, MulK, DivK, KSub, KDiv,           // KSub/KDiv: R[a] = K[c] op R[b]
	Neg, Plus, BitNot, Not, Inc, Dec, ToNumeric, Typeof, ToKey, ToStr, // R[a] = op R[b]
	Concat,       // R[a] = string concat of R[b .. b+c) (template literals; each already ToStr'd)
	// --- comparisons producing a boolean: R[a] = R[b] op R[c]
	Lt, Le, Gt, Ge, Eq, Ne, SEq, SNe, InstanceOf, In,
	// --- control flow. bc or c is the offset.
	Jmp,          // off = bc
	JTrue, JFalse, JNullish, JNotNullish, JUndef, JNotUndef, // test R[a], off = bc
	JLt, JLe, JGt, JGe, JNLt, JNLe, JNGt, JNGe,   // R[a] op R[b], off = c. JN* = !(a op b) (NaN-correct negation)
	JEq, JNe, JSEq, JSNe,
	JLtI, JLeI, JGtI, JGeI, JNLtI, JNLeI, JNGtI, JNGeI, JSEqI, JSNeI, // b is signed imm16
	JSEqK, JSNeK,                                 // R[a] vs K[b]
	Switch,       // dense int switch: R[a], table K[c] (Jump_Table), else fall through
	LoopHint,     // loop header marker executed once on entry; tier-up / OSR anchor
	// --- properties
	GetProp,      // R[a] = R[b][K[c]]            +2 IC
	GetLength,    // R[a] = R[b].length           +2 IC   (K[c] = "length")
	SetProp,      // R[a][K[c]] = R[b]            +2 IC   x bit0 strict
	GetElem,      // R[a] = R[b][R[c]]
	SetElem,      // R[a][R[b]] = R[c]            x bit0 strict
	DelProp, DelElem,  // R[a] = delete R[b][K[c] | R[c]]   x bit0 strict
	GetSuper, SetSuper, // R[a] = super[R[b]] ; super[R[a]] = R[b]   x bit0 strict
	DefField,     // CreateDataProperty(R[a], K[c], R[b])  +2 IC
	DefElem,      // CreateDataProperty(R[a], R[b], R[c])
	DefMethod,    // R[a][R[b]] = R[c]  as method. x: bit0 enumerable, bits1-2: 0 method 1 getter 2 setter; sets home object + name
	SetProto,     // __proto__: v in literals. R[a].[[Prototype]] = R[b] if object|null
	SetFnName,    // anonymous function name inference. R[a] fn, R[b] key, x: 0 none 1 get 2 set
	SetHome,      // R[a].home = R[b]
	CopyProps,    // object spread: copy own enumerable R[b] into R[a]
	RestProps,    // R[a] = rest object of R[b] excluding keys R[a+1 .. a+1+c)
	NewPrivName,  // R[a] = fresh private name (a Symbol with flag) described K[c]
	GetPriv, SetPriv, DefPriv, InPriv, // GetPriv R[a]=R[b][R[c]]; SetPriv/DefPriv R[a][R[b]]=R[c]; InPriv R[a]= R[b] in R[c]. DefPriv x as DefMethod, 3=field
	// --- allocation
	NewObject,    // R[a] = {}  with inline capacity b
	NewObjectLit, // R[a] = object of literal template K[c], slot values from R[b..]
	NewArray,     // R[a] = [R[b .. b+c)]   (EMPTY = hole)
	ArrayPush,    // append R[b] to array R[a]
	ArraySpread,  // append all of iterable R[b] to array R[a]
	NewRegExp,    // R[a] = regexp K[c]
	TemplateObj,  // R[a] = template object K[c] (cached per site)
	Closure,      // R[a] = closure of code.inner[bc]
	NewClass,     // R[a]=ctor, R[a+1]=prototype. R[b] = heritage or EMPTY; code.inner[c]
	InitFields,   // run the field-initialiser function of the active constructor on `this`
	CreateArgs,   // R[a] = arguments object. x=1 mapped. Must be first in the prologue (reads extras above nparams via vm.argc)
	CreateRest,   // R[a] = rest array from argument index b. Prologue.
	// --- calls
	Call,         // R[a] = call frame at R[b], argc c
	CallSpread,   // R[a] = call frame at R[b], arguments from array R[b+4]
	New,          // like Call; R[b+0] ctor, R[b+3] new.target
	NewSpread,
	SuperCall,    // R[b+3] = new.target; binds `this`, runs field initialisers; R[a] = this
	SuperCallSpread,
	SuperCtor,    // R[a] = [[GetPrototypeOf]] of active function
	CallEval,     // possibly-direct eval; like Call, K-index of scope descriptor in x + following word (+1)
	CreateThis,   // prologue of base constructors: base[-1] (new.target) -> new object. R[a] = new.target if x=1
	NewTarget,    // prologue: R[a] = new.target or undefined
	CtorReturn,   // return R[a] if object, else `this` (derived: undefined required, this must be bound)
	Return, ReturnUndef,
	// --- iteration. Iterator state occupies R[b .. b+3): iterator, next method, fast-path state.
	GetIter,      // R[a..a+3) = iterator of R[b].  x=1 async. Fast path: pristine arrays => R[a]=array, R[a+1]=EMPTY, R[a+2]=index
	IterNext,     // R[a] = next value of iterator at R[b]; jump c when done
	IterClose,    // IteratorClose(R[a]). x=1: completion is a throw => swallow errors from return()
	IterRest,     // R[a] = array of all remaining values of iterator R[b]
	ForInPrep,    // R[a..a+2) = for-in state over R[b]
	ForInNext,    // R[a] = next key of R[b]; jump c when done
	// --- exceptions. Handlers are in code.handlers; entering one starts at a Catch.
	Throw, Catch, // Catch: R[a] = pending exception (cleared)
	ThrowErr,     // throw builtin error: a = kind(0 Type,1 Ref,2 Syntax,3 Range), message K[c]
	// --- generators / async
	GenStart,     // prologue of generator/async functions: capture frame, return generator / start async
	Yield,        // R[a] = yield R[b]. On resume: next -> continue; throw -> throw; return -> runs `finally`s: see x/c
	              //   after resume R[a+1] = int resume kind (0 next,1 throw,2 return); Yield itself throws for 1
	Await,        // R[a] = await R[b]
	AsyncReturn,  // resolve the async function/generator with R[a]
	// --- dynamic scope (`with`, sloppy direct eval)
	GetDyn, SetDyn, DelDyn, TypeofDyn, CallDyn, PushWith,
	// --- modules
	ImportCall,   // R[a] = import(R[b])
	ImportMeta,
	Debugger,
	Wide,         // reserved

	// ==== everything below is owned by the interpreter: quickened forms and superinstructions.
	// The compiler never emits these unless documented in ARCHITECTURE.md.
	Exit,         // return address of vm_call frames
	GetPropInline, GetPropOOL, GetPropProto, GetPropPoly, GetPropMega, GetPropPrim,
	SetPropInline, SetPropOOL, SetPropAdd, SetPropPoly,
	GetGlobalBox, SetGlobalBox,
	Q_LAST,
}

// Extra words following word 0.
op_words :: proc "contextless" (op: Op) -> int {
	#partial switch op {
	case .GetProp, .GetLength, .SetProp, .DefField,
	     .GetPropInline, .GetPropOOL, .GetPropProto, .GetPropPoly, .GetPropMega, .GetPropPrim,
	     .SetPropInline, .SetPropOOL, .SetPropAdd, .SetPropPoly: return 2
	case .GetGlobal, .SetGlobal, .GetGlobalBox, .SetGlobalBox, .CallEval: return 1
	}
	return 0
}

Handler :: struct { start, end, target: u32 } // word ranges [start,end); innermost first
Upval_Desc :: struct { from_parent_reg: bool, index: u16 } // R[index] of the creating frame (raw copy), or its U[index]
Line_Entry :: struct { pc: u32, pos: u32 } // source byte offset; sorted by pc
Code_Flag :: enum u16 { Strict, Arrow, Method, Generator, Async, Class_Ctor, Derived, Uses_Args, Uses_This, Has_Fields, Module, Eval, No_Construct }
Object_Template :: struct { using cell: Cell, shape_id: Shape_Id, n: u32, keys: [^]Key } // cell .Internal
Jump_Table :: struct { using cell: Cell, lo, n: i32, off: [^]i32 }                       // cell .Internal
Global_Decls :: struct { using cell: Cell, lets, consts, vars, funcs: []Key }            // cell .Internal

// Immutable function template, shared by all closures. Hot call-path fields first.
Code :: struct {
	using cell: Cell,
	ins:      [^]Ins,
	k:        [^]Value,
	nregs:    u32, // registers incl. params, excluding outgoing frame headers' args already counted
	nparams:  u16, // registers the call must initialise (missing args => UNDEFINED)
	n_upvals: u16,
	cflags:   bit_set[Code_Flag; u16],
	length:   u16, // fn.length
	hot:      u32, // tiering counter, reserved
	jit:      rawptr, // reserved: compiled entry
	// cold
	name:     ^String,
	n_ins, n_k: u32,
	inner:    []^Code,
	upvals:   []Upval_Desc,
	handlers: []Handler,
	lines:    []Line_Entry,
	source:   ^Source,
	pos, end: u32, // source range for toString
	fields:   ^Code, // class field initialiser, or nil
	ctor_inline_hint: u8, // number of distinct this.x = assignments
}
Source :: struct { name: string, text: string /* utf-8 (WTF-8 for lone surrogates) */ }
