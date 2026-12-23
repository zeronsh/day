package day

import "base:intrinsics"
import "core:simd"
import "core:slice"

Re_First :: struct { bits, through: Re_Bits }
Re_Follow :: struct { bits: Re_Bits, accept: bool }

@(private="file")
FULL_BITS :: Re_Bits{max(u64), max(u64), max(u64), max(u64), 3}
@(private="file")
FULL :: Re_Follow{bits = FULL_BITS}
@(private="file")
UNROLL_LIMIT :: 96
@(private="file")
WIDE_BIT :: u64(1) << (RE_WIDE_INDEX & 63)
@(private="file")
END_BIT :: u64(1) << (RE_END_INDEX & 63)

@(private="file")
Ir_Kind :: enum u8 {
	Empty, Never, Text, Words, Set, Points, Seq, Alt, Group, Repeat, Look, Line_Start, Line_End, Word_Boundary, Not_Word_Boundary, Reference,
}

@(private="file")
Ir :: struct {
	kind: Ir_Kind,
	greedy, behind, negated, fold, multiline, closed, leading, possessive: bool,
	min, max: i32,
	min_len, max_len, size: i32,
	group, groups_from, groups_to: i32,
	kids: []^Ir,
	using _: struct #raw_union { units: []u16, set: []Re_Range, refs: []int, words: []^Re_Node },
	masks: []u16,
	first: Re_First,
}

@(private="file")
Label :: distinct int
@(private="file")
Fixup_Kind :: enum u8 { Label, Data, Restore }
@(private="file")
Fixup :: struct { word: int, kind: Fixup_Kind, value: int }

@(private="file")
Builder :: struct {
	wide, unicode, captures, has_references, straight, backward, quick, shortened: bool,
	code: [dynamic]u64,
	data: [dynamic]u8,
	labels: [dynamic]int,
	fixups: [dynamic]Fixup,
	skip_words: [dynamic]Fixup,
	data_fixups: [dynamic]Fixup,
	bit_sets: [dynamic]Interned_Bits,
	classes: [dynamic]Interned_Class,
	narrow: [dynamic]Interned_Narrow,
	n_regs: int,
	skip_register: int,
	fail_label: Label,
	guarded: bool,
	unmemoized, n_memo, counts, counter: int,
	memo_words: [dynamic]int,
	floor: uintptr,
	restored: [2]int,
	run: struct { word: int, target: Label },
}
@(private="file")
Interned_Bits :: struct { bits: Re_Bits, offset: int }
@(private="file")
INTERNED_MAX :: 64
@(private="file")
Interned_Class :: struct { set: []Re_Range, offset: int }
@(private="file")
Interned_Narrow :: struct { bits: Re_Bits, offset: int }

Re_Variant :: bit_set[enum u8 { Wide, Captures, Guarded }; u8]
RE_QUICK_RUNS :: #config(DAY_RE_QUICK_RUNS, 4)
RE_QUICK_LENGTH :: 256

Re_Program :: struct #align (16) {
	next:     ^Re_Program,
	bytes:    u32,
	variant:  Re_Variant,
	n_regs:   u32,
	n_groups: u16,
	n_memo:   u16,
	runs:     u8,
	quick:    bool,
	direct:   Re_Direct,
	body:     u32,
	final:    u32,
	operand:  u32,
}

re_code :: #force_inline proc "contextless" (p: ^Re_Program) -> [^]u64 { return ([^]u64)(uintptr(p) + size_of(Re_Program)) }

re_build :: proc(ast: ^Re_Ast, unicode: bool, variant: Re_Variant, quick: bool) -> ^Re_Program {
	wide, captures, guarded := .Wide in variant, .Captures in variant, .Guarded in variant
	heap := context.allocator
	context.allocator = context.temp_allocator
	b := Builder{wide = wide, unicode = unicode, captures = captures, has_references = ast.has_backrefs, guarded = guarded, quick = quick, counter = -1, restored = {max(int), 0}}
	if a := arena_of(context.allocator); a != nil { a.floor = &b.floor }
	b.code, b.fixups, b.labels = make_dynamic(u64, 64), make_dynamic(Fixup, 24), make_dynamic(int, 16)
	defer if a := arena_of(context.allocator); a != nil { a.floor = nil }
	b.unmemoized = int(b.has_references)
	b.n_regs = captures ? 2 * ast.n_groups : 2
	root := lower(&b, ast.root)
	analyze(&b, root)
	if !b.has_references { mark_leading_run(root) }
	b.fail_label = new_label(&b)
	direct, operand := emit_direct(&b, root)
	start := new_label(&b)
	if direct == .None { emit_scan(&b, root, start) }
	place(&b, start)
	body := len(b.code)
	closed := make_list(bool, ast.n_groups)
	b.straight = !reads_open_group(root, closed)
	accept := Re_Follow{bits = FULL_BITS, accept = true}
	emit(&b, root, accept, false)
	if b.floor != 0 || guarded && b.n_memo == 0 { return nil }
	for at in b.memo_words { b.code[at] = u64(b.n_memo) }
	word(&b, op(re_op_match))
	final := len(b.code)
	word(&b, op(re_op_no_match))
	place(&b, b.fail_label)
	word(&b, op(re_op_fail))
	if b.skip_register == 0 { b.skip_register = new_register(&b) }
	for f in b.skip_words { b.code[f.word] = u64(f.kind == .Label ? b.n_regs + 2 : b.skip_register) }
	restore := len(b.code) - RE_RESTORE_WORDS * b.restored[0]
	for r in b.restored[0] ..< b.restored[1] {
		word(&b, op(re_op_restore))
		word(&b, u64(r))
	}

	code_bytes := len(b.code) * 8
	data_at := (size_of(Re_Program) + code_bytes + 15) &~ 15
	total := data_at + len(b.data)
	if total > int(max(u32)) { return nil }
	blob, _ := make([]u8, total, heap)
	if blob == nil { return nil }
	program := (^Re_Program)(raw_data(blob))
	base := uintptr(program)
	code := ([^]u64)(base + size_of(Re_Program))
	data := base + uintptr(data_at)
	copy(code[:len(b.code)], b.code[:])
	copy(([^]u8)(data)[:len(b.data)], b.data[:])
	for f in b.fixups {
		switch f.kind {
		case .Label:
			at := b.labels[f.value]
			if at < 0 { at = b.labels[-1 - at] }
			code[f.word] = u64(uintptr(&code[at]))
		case .Data: code[f.word] = u64(data + uintptr(f.value))
		case .Restore: code[f.word] = u64(uintptr(&code[restore + RE_RESTORE_WORDS * f.value]))
		}
	}
	for f in b.data_fixups { (^u64)(data + uintptr(f.word))^ = u64(data + uintptr(f.value)) }
	program^ = {nil, u32(total), variant, u32(b.n_regs), captures ? u16(ast.n_groups) : 1, u16(b.n_memo), 0, b.shortened && direct == .None, direct, u32(body), u32(final), u32(data_at + operand)}
	return program
}

@(private="file")
new_ir :: proc(kind: Ir_Kind) -> ^Ir {
	n := new(Ir)
	n.kind = kind
	return n
}

@(private="file")
text_ir :: proc(units: []u16, masks: []u16) -> ^Ir {
	n := new_ir(.Text)
	n.units, n.masks = units, masks
	return n
}

@(private="file")
unit_ir :: proc(c: u16) -> ^Ir {
	Unit_Ir :: struct { ir: Ir, unit, mask: [1]u16 }
	n := new(Unit_Ir)
	n.unit[0] = c
	n.ir.kind, n.ir.units, n.ir.masks = .Text, n.unit[:], n.mask[:]
	return &n.ir
}

@(private="file")
lower_set :: proc(b: ^Builder, ranges: []Re_Range) -> ^Ir {
	limit := b.wide ? (b.unicode ? RE_MAX_CP : 0xffff) : 0xff
	if len(ranges) == 1 && ranges[0].lo == ranges[0].hi {
		c := ranges[0].lo
		if c > limit { return new_ir(.Never) }
		if c < 0xd800 || !b.unicode { return unit_ir(u16(c)) }
	}
	set := len(ranges) == 1 ? clone_list(ranges) : ranges
	for len(set) > 0 && set[len(set) - 1].lo > limit { set = set[:len(set) - 1] }
	if len(set) == 0 { return new_ir(.Never) }
	if set[len(set) - 1].hi > limit {
		set = clone_list(set)
		set[len(set) - 1].hi = limit
	}
	kind := Ir_Kind.Set
	closed := false
	if b.wide && b.unicode {
		special := re_set_intersect(set, []Re_Range{{0xd800, 0xdfff}, {0x10000, RE_MAX_CP}})
		if len(special) > 0 {
			kind = .Points
			closed = len(special) == 2 && special[0] == {0xd800, 0xdfff} && special[1] == {0x10000, RE_MAX_CP}
		}
	}
	if kind == .Set {
		if c, single := re_set_single(set); single { return unit_ir(u16(c)) }
		if len(set) == 2 && set[0].lo == set[0].hi && set[1].lo == set[1].hi && set[0].lo | 32 == set[1].lo && set[0].lo != set[1].lo {
			return text_ir(clone_list([]u16{u16(set[1].lo)}), clone_list([]u16{32}))
		}
	}
	n := new_ir(kind)
	n.set = set
	n.closed = closed
	return n
}

@(private="file")
unit_ranges :: proc(n: ^Ir) -> (set: Re_Set, ok: bool) {
	#partial switch n.kind {
	case .Text:
		if len(n.units) != 1 { return nil, false }
		c := u32(n.units[0])
		set = re_set_of({c, c})
		if n.masks[0] != 0 { inject_at(&set, 0, Re_Range{c ~ u32(n.masks[0]), c ~ u32(n.masks[0])}) }
		return set, true
	case .Set:
		return re_set_of(..n.set), true
	}
	return nil, false
}

@(private="file")
lower :: proc(b: ^Builder, node: ^Re_Node) -> ^Ir {
	if b.floor != 0 { return new_ir(.Empty) }
	switch node.kind {
	case .Empty: return new_ir(.Empty)
	case .Char:
		if node.char > 0xffff {
			if !b.wide { return new_ir(.Never) }
			c := node.char - 0x10000
			return text_ir(clone_list([]u16{u16(0xd800 + c >> 10), u16(0xdc00 + c & 0x3ff)}), make_list(u16, 2))
		}
		return lower_set(b, []Re_Range{{node.char, node.char}})
	case .Text: return lower_text(b, node)
	case .Set: return lower_set(b, node.set)
	case .Seq: return lower_seq(b, node)
	case .Alt: return lower_alt(b, node)
	case .Group:
		kid := lower(b, node.kids[0])
		if !b.captures || kid.kind == .Never { return kid }
		n := new_ir(.Group)
		n.kids = clone_list([]^Ir{kid})
		n.group = i32(node.group)
		return n
	case .Repeat:
		kid := lower(b, node.kids[0])
		if node.max == 0 || kid.kind == .Empty { return new_ir(.Empty) }
		if kid.kind == .Never { return new_ir(node.min == 0 ? .Empty : .Never) }
		if node.min == 1 && node.max == 1 { return kid }
		if node.min == node.max && kid.kind == .Text && int(node.min) * len(kid.units) <= 16 {
			units, masks: [dynamic]u16
			for _ in 0 ..< node.min {
				append_list(&units, kid.units)
				append_list(&masks, kid.masks)
			}
			return text_ir(units[:], masks[:])
		}
		n := new_ir(.Repeat)
		n.kids = clone_list([]^Ir{kid})
		n.min, n.max, n.greedy = node.min, node.max, node.greedy
		if b.captures { n.groups_from, n.groups_to = i32(node.groups_from), i32(node.groups_to) }
		return n
	case .Look:
		outer := b.backward
		b.backward = node.behind
		kid := lower(b, node.kids[0])
		b.backward = outer
		if kid.kind == .Never || kid.kind == .Empty { return new_ir((kid.kind == .Empty) != node.negated ? .Empty : .Never) }
		n := new_ir(.Look)
		n.kids = clone_list([]^Ir{kid})
		n.behind, n.negated = node.behind, node.negated
		if b.captures { n.groups_from, n.groups_to = i32(node.groups_from), i32(node.groups_to) }
		return n
	case .Line_Start, .Line_End:
		n := new_ir(node.kind == .Line_Start ? .Line_Start : .Line_End)
		n.multiline = node.multiline
		return n
	case .Word_Boundary, .Not_Word_Boundary:
		n := new_ir(node.kind == .Word_Boundary ? .Word_Boundary : .Not_Word_Boundary)
		n.fold = node.ignore_case
		return n
	case .Backref:
		n := new_ir(.Reference)
		n.refs = node.refs
		n.fold = node.ignore_case
		return n
	}
	unreachable()
}

@(private="file")
lower_text :: proc(b: ^Builder, node: ^Re_Node) -> ^Ir {
	if !b.wide { for u in node.text { if u > 0xff { return new_ir(.Never) } } }
	units, masks := node.text, make_list(u16, len(node.text))
	if node.ignore_case {
		units = clone_list(units)
		for &u, i in units { if (u | 32) - 'a' < 26 { u, masks[i] = u | 32, 32 } }
	}
	return text_ir(units, masks)
}

@(private="file")
append_joined :: proc(kids: ^[dynamic]^Ir, n: ^Ir) {
	if n.kind == .Empty { return }
	if n.kind == .Seq {
		for k in n.kids { append_joined(kids, k) }
		return
	}
	if n.kind == .Text && len(kids) > 0 && kids[len(kids) - 1].kind == .Text {
		last := kids[len(kids) - 1]
		kids[len(kids) - 1] = text_ir(slice.concatenate([][]u16{last.units, n.units}), slice.concatenate([][]u16{last.masks, n.masks}))
		return
	}
	if len(kids) > 0 {
		if joined := join_repeats(kids[len(kids) - 1], n); joined != nil {
			kids[len(kids) - 1] = joined
			return
		}
	}
	append_one(kids, n)
}

@(private="file")
join_repeats :: proc(a, b: ^Ir) -> ^Ir {
	if a.kind != .Repeat && b.kind != .Repeat || a.kind == .Repeat && b.kind == .Repeat && a.greedy != b.greedy { return nil }
	x := a.kind == .Repeat ? a.kids[0] : a
	y := b.kind == .Repeat ? b.kids[0] : b
	if x.kind != y.kind { return nil }
	#partial switch x.kind {
	case .Text: if len(x.units) != 1 || len(y.units) != 1 || x.units[0] != y.units[0] || x.masks[0] != y.masks[0] { return nil }
	case .Set: if !slice.equal(x.set, y.set) { return nil }
	case: return nil
	}
	n := new_ir(.Repeat)
	n^ = a.kind == .Repeat ? a^ : b^
	n.min, n.max = 0, 0
	for k in ([2]^Ir{a, b}) {
		n.min = add_length(n.min, k.kind == .Repeat ? k.min : 1)
		n.max = add_length(n.max, k.kind == .Repeat ? k.max : 1)
	}
	return n
}

@(private="file")
lower_seq :: proc(b: ^Builder, node: ^Re_Node) -> ^Ir {
	kids: [dynamic]^Ir
	Run :: struct { first: ^Ir, units, masks: [dynamic]u16 }
	flush :: proc(kids: ^[dynamic]^Ir, run: ^Run) {
		if run.first == nil { return }
		append_joined(kids, len(run.units) == 0 ? run.first : text_ir(run.units[:], run.masks[:]))
		run^ = {}
	}
	run: Run
	for k in node.kids {
		n := lower(b, k)
		if n.kind == .Never { return n }
		if n.kind != .Text {
			flush(&kids, &run)
			append_joined(&kids, n)
			continue
		}
		if run.first == nil { run.first = n; continue }
		if len(run.units) == 0 {
			append_list(&run.units, run.first.units)
			append_list(&run.masks, run.first.masks)
		}
		append_list(&run.units, n.units)
		append_list(&run.masks, n.masks)
	}
	flush(&kids, &run)
	switch len(kids) {
	case 0: return new_ir(.Empty)
	case 1: return kids[0]
	}
	n := new_ir(.Seq)
	n.kids = kids[:]
	return n
}

@(private="file")
lower_alt :: proc(b: ^Builder, node: ^Re_Node) -> ^Ir {
	if b.quick && !b.backward && is_word_list(b, node.kids) {
		b.shortened = true
		n := new_ir(.Words)
		n.words = node.kids
		n.fold = node.kids[0].ignore_case
		return n
	}
	kids: [dynamic]^Ir
	for k in node.kids {
		n := lower(b, k)
		if n.kind == .Never { continue }
		if len(kids) > 0 {
			last := kids[len(kids) - 1]
			x, x_ok := unit_ranges(last)
			y, y_ok := unit_ranges(n)
			if x_ok && y_ok {
				append_list(&x, y[:])
				re_set_normalize(&x)
				kids[len(kids) - 1] = lower_set(b, x[:])
				continue
			}
		}
		append_one(&kids, n)
	}
	b.shortened ||= b.quick && len(kids) > 1
	return alternation(kids[:], b.backward || b.quick ? FACTOR_DEPTH : 0)
}

@(private="file")
is_word_list :: proc(b: ^Builder, kids: []^Re_Node) -> bool {
	for k in kids {
		if k.kind != .Text || k.ignore_case != kids[0].ignore_case || len(k.text) > 255 { return false }
		if !b.wide { for u in k.text { if u > 0xff { return false } } }
	}
	return true
}

@(private="file")
FACTOR_DEPTH :: 64

@(private="file")
alternation :: proc(kids: []^Ir, depth: int) -> ^Ir {
	kids := kids
	if len(kids) > 1 && depth < FACTOR_DEPTH { kids = factor_prefixes(kids, depth) }
	switch len(kids) {
	case 0: return new_ir(.Never)
	case 1: return kids[0]
	}
	n := new_ir(.Alt)
	n.kids = kids
	return n
}

@(private="file")
leading_text :: proc(n: ^Ir) -> ^Ir {
	if n.kind == .Text { return n }
	if n.kind == .Seq && n.kids[0].kind == .Text { return n.kids[0] }
	return nil
}

@(private="file")
drop_prefix :: proc(n: ^Ir, count: int) -> ^Ir {
	text := leading_text(n)
	rest := len(text.units) > count ? text_ir(text.units[count:], text.masks[count:]) : nil
	if n.kind == .Text { return rest != nil ? rest : new_ir(.Empty) }
	if rest == nil && len(n.kids) == 2 { return n.kids[1] }
	out := new_ir(.Seq)
	if rest == nil {
		out.kids = n.kids[1:]
	} else {
		out.kids = clone_list(n.kids)
		out.kids[0] = rest
	}
	return out
}

@(private="file")
factor_prefixes :: proc(kids: []^Ir, depth: int) -> []^Ir {
	Group :: struct { members: [dynamic]^Ir, shared, older: int, key: u16 }
	Newest :: [64]i32
	out: [dynamic]^Ir
	groups: [dynamic]Group
	newest: Newest
	flush :: proc(out: ^[dynamic]^Ir, groups: ^[dynamic]Group, newest: ^Newest, depth: int) {
		for g in groups {
			if len(g.members) == 1 { append_one(out, g.members[0]); continue }
			head := leading_text(g.members[0])
			tails := make_list(^Ir, len(g.members))
			for m, i in g.members { tails[i] = drop_prefix(m, g.shared) }
			joined := new_ir(.Seq)
			joined.kids = clone_list([]^Ir{text_ir(head.units[:g.shared], head.masks[:g.shared]), alternation(tails, depth + 1)})
			append_one(out, joined)
		}
		clear(groups)
		newest^ = {}
	}
	for k in kids {
		text := leading_text(k)
		if text == nil {
			flush(&out, &groups, &newest, depth)
			append_one(&out, k)
			continue
		}
		key := text.units[0] | 32
		at := int(newest[key & 63]) - 1
		for at >= 0 && groups[at].key != key { at = groups[at].older }
		if at >= 0 {
			g := &groups[at]
			head := leading_text(g.members[0])
			same := 0
			for same < min(g.shared, len(text.units)) && head.units[same] == text.units[same] && head.masks[same] == text.masks[same] { same += 1 }
			if same > 0 {
				append_one(&g.members, k)
				g.shared = same
				continue
			}
			if text.masks[0] != 0 || head.masks[0] != 0 { flush(&out, &groups, &newest, depth) }
		}
		members: [dynamic]^Ir
		append_one(&members, k)
		append_one(&groups, Group{members, len(text.units), int(newest[key & 63]) - 1, key})
		newest[key & 63] = i32(len(groups))
	}
	flush(&out, &groups, &newest, depth)
	return out[:]
}

@(private="file")
fill_bits :: proc(words: []u64, lo, hi: u32) {
	for i in lo >> 6 ..= hi >> 6 {
		from, to := max(lo, i << 6) & 63, min(hi, i << 6 | 63) & 63
		words[i] |= max(u64) >> (63 - (to - from)) << from
	}
}

@(private="file")
set_bits :: proc(ranges: []Re_Range) -> (bits: Re_Bits) {
	for r in ranges {
		if r.hi >= 256 { bits[4] |= WIDE_BIT }
		if r.lo < 256 { fill_bits(bits[:4], r.lo, min(r.hi, 255)) }
	}
	return bits
}

@(private="file")
add_unit :: #force_inline proc(bits: ^Re_Bits, unit, mask: u16) {
	words := ([^]u64)(bits)
	x, y := min(unit, RE_WIDE_INDEX), min(unit ~ mask, RE_WIDE_INDEX)
	words[x >> 6] |= 1 << (x & 63)
	words[y >> 6] |= 1 << (y & 63)
}

@(private="file")
bits_ranges :: proc(b: ^Builder, bits: Re_Bits) -> Re_Set {
	set: Re_Set
	bits := bits
	for w, i in bits[:4] {
		for rest := u64(w); rest != 0; {
			from := intrinsics.count_trailing_zeros(rest)
			length := intrinsics.count_trailing_zeros(~u64(rest >> from))
			lo := u32(i) << 6 + u32(from)
			re_set_add(&set, lo, lo + u32(length) - 1)
			if from + length == 64 { break }
			rest &= max(u64) << (from + length)
		}
	}
	if b.wide && bits[4] & WIDE_BIT != 0 { re_set_add(&set, 256, 0xffff) }
	re_set_normalize(&set)
	return set
}

@(private="file")
disjoint :: #force_inline proc(x, y: Re_Bits) -> bool { return x & y == {} }

@(private="file")
add_length :: proc(a, b: i32) -> i32 { return i32(min(i64(a) + i64(b), i64(RE_INFINITY))) }
@(private="file")
scale_length :: proc(a, n: i32) -> i32 { return a == 0 || n == 0 ? 0 : i32(min(i64(a) * i64(n), i64(RE_INFINITY))) }

@(private="file")
analyze :: proc(b: ^Builder, n: ^Ir) {
	for k in n.kids { analyze(b, k) }
	n.first, n.min_len, n.max_len, n.size = {}, 0, 0, 4
	switch n.kind {
	case .Empty:
		n.first.through = FULL_BITS
		n.size = 0
	case .Never:
	case .Text:
		add_unit(&n.first.bits, n.units[0], n.masks[0])
		n.min_len = i32(len(n.units))
		n.max_len = n.min_len
	case .Words:
		n.min_len = RE_INFINITY
		for k in n.words {
			add_unit(&n.first.bits, k.text[0], n.fold && (k.text[0] | 32) - 'a' < 26 ? 32 : 0)
			n.min_len = min(n.min_len, i32(len(k.text)))
			n.max_len = max(n.max_len, i32(len(k.text)))
		}
	case .Set:
		n.first.bits = set_bits(n.set)
		n.min_len, n.max_len = 1, 1
	case .Points:
		n.first.bits = set_bits(n.set)
		n.min_len, n.max_len = 1, 2
	case .Seq:
		n.first.through = FULL_BITS
		n.size = 0
		for k in n.kids {
			n.first.bits |= n.first.through & k.first.bits
			n.first.through &= k.first.through
			n.min_len = add_length(n.min_len, k.min_len)
			n.max_len = add_length(n.max_len, k.max_len)
			n.size += k.size
		}
	case .Alt:
		n.min_len = RE_INFINITY
		for k in n.kids {
			n.first.bits |= k.first.bits
			n.first.through |= k.first.through
			n.min_len = min(n.min_len, k.min_len)
			n.max_len = max(n.max_len, k.max_len)
			n.size += k.size + 8
		}
	case .Group:
		k := n.kids[0]
		n.first, n.min_len, n.max_len, n.size = k.first, k.min_len, k.max_len, k.size + 6
	case .Repeat:
		k := n.kids[0]
		n.first = k.first
		if n.min == 0 { n.first.through = FULL_BITS }
		n.min_len = scale_length(k.min_len, n.min)
		n.max_len = scale_length(k.max_len, n.max)
		n.size = unrolls(n) ? scale_length(add_length(k.size, 12), copies(n)) : k.size + 24
	case .Look:
		k := n.kids[0]
		n.first.through = FULL_BITS
		if !n.behind {
			if !n.negated {
				n.first.through = k.first.bits | k.first.through
			} else if is_unit(k) {
				n.first.through = FULL_BITS &~ k.first.bits
				n.first.through[4] |= WIDE_BIT
			}
		}
		n.size = k.size + 10
	case .Line_Start, .Word_Boundary, .Not_Word_Boundary:
		n.first.through = FULL_BITS
	case .Line_End:
		n.first.through = n.multiline ? set_bits([]Re_Range{{10, 10}, {13, 13}, {0x2028, 0x2029}}) : {}
		n.first.through[4] |= END_BIT
	case .Reference:
		n.first = {FULL_BITS, FULL_BITS}
		n.max_len = RE_INFINITY
	}
	if !b.wide {
		n.first.bits[4] &~= WIDE_BIT
		n.first.through[4] &~= WIDE_BIT
	}
}

@(private="file")
mark_leading_run :: proc(n: ^Ir) {
	#partial switch n.kind {
	case .Group: mark_leading_run(n.kids[0])
	case .Seq:
		for k in n.kids { if k.max_len > 0 { mark_leading_run(k); return } }
	case .Repeat: n.leading = n.max == RE_INFINITY
	}
}

@(private="file")
skip_word :: proc(b: ^Builder, n: ^Ir) {
	append_one(&b.skip_words, Fixup{len(b.code), n.leading ? .Label : .Data, 0})
	word(b, 0)
}

@(private="file")
copies :: proc(n: ^Ir) -> i32 {
	if n.max != RE_INFINITY { return n.max }
	return n.kids[0].min_len == 0 ? add_length(n.min, 1) : max(n.min, 1)
}

@(private="file")
unrolls :: proc(n: ^Ir) -> bool { return copies(n) == 1 || i64(copies(n)) * i64(n.kids[0].size + 12) <= UNROLL_LIMIT }

@(private="file")
follow_through :: proc(n: ^Ir, follow: Re_Follow) -> Re_Follow {
	if n.kind == .Empty { return follow }
	return {bits = n.first.bits | n.first.through & follow.bits}
}

@(private="file")
op :: proc(f: Re_Op) -> u64 { return u64(uintptr(rawptr(f))) }
@(private="file")
word :: proc(b: ^Builder, values: ..u64) { for v in values { append_one(&b.code, v) } }
@(private="file")
new_label :: proc(b: ^Builder) -> Label {
	append_one(&b.labels, -1)
	return Label(len(b.labels) - 1)
}
@(private="file")
place :: proc(b: ^Builder, l: Label) { b.labels[l] = len(b.code) }
@(private="file")
here :: proc(b: ^Builder) -> Label {
	l := new_label(b)
	place(b, l)
	return l
}
@(private="file")
label_word :: proc(b: ^Builder, l: Label) {
	append_one(&b.fixups, Fixup{len(b.code), .Label, int(l)})
	word(b, 0)
}
@(private="file")
data_word :: proc(b: ^Builder, offset: int) {
	append_one(&b.fixups, Fixup{len(b.code), .Data, offset})
	word(b, 0)
}
@(private="file")
restore_word :: proc(b: ^Builder, r: int, count := 1) {
	b.restored = {min(b.restored[0], r), max(b.restored[1], r + count)}
	append_one(&b.fixups, Fixup{len(b.code), .Restore, r})
	word(b, 0)
}

@(private="file")
add_data :: proc(b: ^Builder, bytes: []u8, align := 16) -> int {
	for len(b.data) % align != 0 { append_one(&b.data, 0) }
	offset := len(b.data)
	append_list(&b.data, bytes)
	return offset
}

@(private="file")
bits_word :: proc(b: ^Builder, bits: Re_Bits) {
	for s in b.bit_sets { if s.bits == bits { data_word(b, s.offset); return } }
	bits := bits
	offset := add_data(b, slice.bytes_from_ptr(&bits, size_of(bits)), 8)
	append_one(&b.bit_sets, Interned_Bits{bits, offset})
	data_word(b, offset)
}

@(private="file")
fill_rows :: proc(class: ^Re_Class) {
	V :: #simd[16]u8
	words := ([^]u64)(&class.bits)
	low, high: V
	for quarter in u32(0) ..< 16 {
		q := words[quarter >> 2] >> (quarter & 3 * 16) & 0xffff
		if q == 0 { continue }
		spread := transmute(V)#simd[2]u64{(q & 0xff) * 0x0101_0101_0101_0101, (q >> 8) * 0x0101_0101_0101_0101}
		row := simd.lanes_ne(spread & V{1, 2, 4, 8, 16, 32, 64, 128, 1, 2, 4, 8, 16, 32, 64, 128}, V(0)) & V(u8(1) << (quarter & 7))
		if quarter < 8 { low |= row } else { high |= row }
	}
	class.low_rows, class.high_rows = transmute([16]u8)low, transmute([16]u8)high
}

@(private="file")
make_class :: proc(b: ^Builder, ranges: []Re_Range) -> (class: Re_Class, wide: [dynamic]u16, astral: [dynamic]u32, pages: []u8, blocks: [dynamic][4]u64) {
	class.bits = set_bits(ranges)
	fill_rows(&class)
	for r in ranges {
		if r.lo <= 0xffff && r.hi >= 256 {
			append_one(&wide, u16(max(r.lo, 256)))
			if r.hi < 0xffff { append_one(&wide, u16(r.hi + 1)) }
		}
		if r.hi > 0xffff { append(&astral, max(r.lo, 0x10000), r.hi + 1) }
	}
	class.n_wide, class.n_astral = u32(len(wide)), u32(len(astral))
	if len(wide) > 16 {
		pages = make_list(u8, 256)
		plane := make_list(u64, 1024)
		for r in ranges { if r.lo <= 0xffff { fill_bits(plane, r.lo, min(r.hi, 0xffff)) } }
		for page in 0 ..< 256 {
			block := (^[4]u64)(&plane[page * 4])^
			index := -1
			for known, i in blocks { if known == block { index = i; break } }
			if index < 0 {
				index = len(blocks)
				append_one(&blocks, block)
			}
			pages[page] = u8(index)
		}
		clear(&wide)
	}
	return
}

@(private="file")
add_narrow_class :: proc(b: ^Builder, bits: Re_Bits) -> int {
	for &c in b.narrow { if c.bits == bits { return c.offset } }
	class := Re_Class{bits = bits}
	fill_rows(&class)
	offset := add_data(b, slice.bytes_from_ptr(&class, RE_NARROW_CLASS))
	if len(b.narrow) < INTERNED_MAX { append_one(&b.narrow, Interned_Narrow{bits, offset}) }
	return offset
}

@(private="file")
add_class :: proc(b: ^Builder, ranges: []Re_Range) -> int {
	if !b.wide { return add_narrow_class(b, set_bits(ranges)) }
	for c in b.classes { if slice.equal(c.set, ranges) { return c.offset } }
	class, wide, astral, pages, blocks := make_class(b, ranges)
	offset := add_data(b, slice.bytes_from_ptr(&class, size_of(class)))
	if len(b.classes) < INTERNED_MAX { append_one(&b.classes, Interned_Class{ranges, offset}) }
	link :: proc(b: ^Builder, at: int, bytes: []u8) {
		if len(bytes) == 0 { return }
		append_one(&b.data_fixups, Fixup{at, .Data, add_data(b, bytes, 8)})
	}
	link(b, offset + int(offset_of(Re_Class, wide)), slice.to_bytes(wide[:]))
	link(b, offset + int(offset_of(Re_Class, astral)), slice.to_bytes(astral[:]))
	link(b, offset + int(offset_of(Re_Class, pages)), pages)
	link(b, offset + int(offset_of(Re_Class, blocks)), slice.to_bytes(blocks[:]))
	return offset
}

@(private="file")
Scan :: struct { kind: Re_Scan_Kind, value: u64, bits: Re_Bits, set: Re_Set }

@(private="file")
classify_bits :: proc(stop: Re_Bits) -> Scan {
	stop := stop
	words := ([^]u64)(&stop)
	words[4] = 0
	total, lo, hi, out_lo, out_hi := 0, -1, 0, -1, 0
	for i in 0 ..< 4 {
		w := words[i]
		if w != 0 {
			total += int(intrinsics.count_ones(w))
			if lo < 0 { lo = i << 6 + int(intrinsics.count_trailing_zeros(w)) }
			hi = i << 6 + 63 - int(intrinsics.count_leading_zeros(w))
		}
		if ~w != 0 {
			if out_lo < 0 { out_lo = i << 6 + int(intrinsics.count_trailing_zeros(~w)) }
			out_hi = i << 6 + 63 - int(intrinsics.count_leading_zeros(~w))
		}
	}
	switch {
	case total == 0: return {kind = .Never}
	case total == 1: return {kind = .One, value = u64(lo)}
	case total == 256: return {kind = .Always}
	case total <= 4:
		value, n := u64(0), 0
		for i in 0 ..< 4 { for w := words[i]; w != 0; w &= w - 1 { value |= u64(i << 6 + int(intrinsics.count_trailing_zeros(w))) << uint(16 * n); n += 1 } }
		for ; n < 4; n += 1 { value |= u64(lo) << uint(16 * n) }
		return {kind = .Few, value = value}
	case hi - lo + 1 == total: return {kind = .Inside, value = u64(lo) | u64(hi - lo) << 32}
	case out_hi - out_lo + 1 == 256 - total: return {kind = .Outside, value = u64(out_lo) | u64(out_hi - out_lo) << 32}
	}
	return {kind = .Set, bits = stop}
}

@(private="file")
is_unit :: proc(n: ^Ir) -> bool { return n.kind == .Set || n.kind == .Text && len(n.units) == 1 }

@(private="file")
classify_members :: proc(b: ^Builder, n: ^Ir) -> Scan {
	if !b.wide { return classify_bits(~n.first.bits) }
	set := n.kind == .Points ? re_set_of(..n.set) : unit_ranges(n) or_else nil
	return classify(b, re_set_invert(set))
}

@(private="file")
classify :: proc(b: ^Builder, stop: Re_Set) -> Scan {
	limit := u32(0xffff)
	stop := re_set_intersect(stop[:], []Re_Range{{0, limit}})
	switch len(stop) {
	case 0: return {kind = .Never}
	case 1:
		if stop[0].lo == stop[0].hi { return {kind = .One, value = u64(stop[0].lo)} }
		if stop[0].lo == 0 && stop[0].hi == limit { return {kind = .Always} }
	}
	members: [dynamic]u64
	for r in stop { for c in r.lo ..= min(r.hi, r.lo + 4) { append_one(&members, u64(c)) } }
	if len(members) <= 4 {
		for len(members) < 4 { append_one(&members, members[0]) }
		return {kind = .Few, value = members[0] | members[1] << 16 | members[2] << 32 | members[3] << 48}
	}
	if len(stop) == 1 { return {kind = .Inside, value = u64(stop[0].lo) | u64(stop[0].hi - stop[0].lo) << 32} }
	members_set := re_set_intersect(re_set_invert(stop)[:], []Re_Range{{0, limit}})
	if len(members_set) == 1 { return {kind = .Outside, value = u64(members_set[0].lo) | u64(members_set[0].hi - members_set[0].lo) << 32} }
	return {kind = .Set, set = stop}
}

@(private="file")
scan_word :: proc(b: ^Builder, s: Scan) {
	if s.kind != .Set { word(b, s.value); return }
	data_word(b, b.wide ? add_class(b, s.set[:]) : add_narrow_class(b, s.bits))
}

@(private="file")
Unit_Op :: enum u8 { Unit, Optional, Repeat, Span, Span_Push, Span_Push_Points, Lazy, Lazy_Resume, Peek, Peek_Not, Peek_Behind, Peek_Behind_Not }

@(private="file")
unit_op_of :: proc($T: typeid, $K: Re_Scan_Kind, which: Unit_Op) -> Re_Op {
	switch which {
	case .Unit: return re_op_unit(T, K)
	case .Optional: return re_op_optional_unit(T, K)
	case .Repeat: return re_op_repeat_unit(T, K)
	case .Span: return re_op_span(T, K)
	case .Span_Push: return re_op_span_push(T, K, false)
	case .Span_Push_Points: when T == u16 { return re_op_span_push(T, K, true) }
	case .Lazy: return re_op_lazy(T, K, false)
	case .Lazy_Resume: return re_op_lazy(T, K, true)
	case .Peek: return re_op_peek(T, K, false, false)
	case .Peek_Not: return re_op_peek(T, K, false, true)
	case .Peek_Behind: return re_op_peek(T, K, true, false)
	case .Peek_Behind_Not: return re_op_peek(T, K, true, true)
	}
	unreachable()
}

@(private="file")
unit_op :: proc(b: ^Builder, kind: Re_Scan_Kind, which: Unit_Op) -> u64 {
	choose :: proc($T: typeid, kind: Re_Scan_Kind, which: Unit_Op) -> Re_Op {
		#partial switch kind {
		case .One: return unit_op_of(T, .One, which)
		case .Few: return unit_op_of(T, .Few, which)
		case .Inside: return unit_op_of(T, .Inside, which)
		case .Outside: return unit_op_of(T, .Outside, which)
		case .Set: return unit_op_of(T, .Set, which)
		case .Never: return unit_op_of(T, .Never, which)
		case .Always: return unit_op_of(T, .Always, which)
		}
		unreachable()
	}
	return op(b.wide ? choose(u16, kind, which) : choose(u8, kind, which))
}

@(private="file")
sized :: proc(b: ^Builder, narrow, wide: Re_Op) -> u64 { return op(b.wide ? wide : narrow) }

@(private="file")
emit_text :: proc(b: ^Builder, units, masks: []u16) {
	masked := false
	for m in masks { masked |= m != 0 }
	if len(units) == 1 {
		if masked {
			word(b, sized(b, re_op_char(u8, true), re_op_char(u16, true)), u64(units[0]), u64(masks[0]))
		} else {
			word(b, sized(b, re_op_char(u8, false), re_op_char(u16, false)), u64(units[0]))
		}
		return
	}
	values, bits := unit_bytes(b, units), unit_bytes(b, masks)
	n := len(values)
	if n > 16 {
		word(b, op(re_op_long_string), u64(n))
		data_word(b, add_data(b, values, 8))
		data_word(b, add_data(b, bits, 8))
		return
	}
	width := n >= 8 ? 8 : n >= 4 ? 4 : 2
	read :: proc(bytes: []u8, at, width: int) -> (v: u64) {
		for i in 0 ..< width { v |= u64(bytes[at + i]) << uint(8 * i) }
		return v
	}
	f: Re_Op
	switch width {
	case 8: f = masked ? re_op_string(u64, true) : re_op_string(u64, false)
	case 4: f = masked ? re_op_string(u32, true) : re_op_string(u32, false)
	case 2: f = masked ? re_op_string(u16, true) : re_op_string(u16, false)
	}
	word(b, op(f), u64(n), read(values, 0, width), read(values, n - width, width))
	if masked { word(b, read(bits, 0, width), read(bits, n - width, width)) }
}

@(private="file")
emit_words :: proc(b: ^Builder, n: ^Ir) {
	b.straight = false
	size := unit_size(b)
	total := 1
	for k in n.words { total += len(k.text) + 1 }
	bytes := make_list(u8, total * size)
	units := ([^]u16)(raw_data(bytes))
	at := 0
	for k in n.words {
		if b.wide { units[at] = u16(len(k.text)) } else { bytes[at] = u8(len(k.text)) }
		at += 1
		for u in k.text {
			u := n.fold && (u | 32) - 'a' < 26 ? u | 32 : u
			if b.wide { units[at] = u } else { bytes[at] = u8(u) }
			at += 1
		}
	}
	word(b, sized(b, re_op_words(u8, false), re_op_words(u16, false)))
	data_word(b, add_data(b, bytes, size))
	word(b, n.fold ? 32 : 0, sized(b, re_op_words(u8, true), re_op_words(u16, true)))
}

@(private="file")
unit_bytes :: proc(b: ^Builder, units: []u16) -> []u8 {
	if b.wide { return slice.to_bytes(units) }
	out := make_list(u8, len(units))
	for u, i in units { out[i] = u8(u) }
	return out
}

@(private="file")
unit_size :: proc(b: ^Builder) -> int { return b.wide ? 2 : 1 }

@(private="file")
emit_step_back :: proc(b: ^Builder, n: ^Ir) {
	if n.kind == .Points {
		word(b, op(re_op_step_back_point))
	} else {
		word(b, op(re_op_step_back), u64(int(n.min_len) * unit_size(b)))
	}
}

@(private="file")
emit_single :: proc(b: ^Builder, n: ^Ir) {
	#partial switch n.kind {
	case .Text: emit_text(b, n.units, n.masks)
	case .Set:
		s := classify_members(b, n)
		word(b, unit_op(b, s.kind, .Unit))
		scan_word(b, s)
	case .Points:
		word(b, op(re_op_point))
		data_word(b, add_class(b, n.set))
	}
}

@(private="file")
emit_capture :: proc(b: ^Builder, r: int) {
	if b.straight {
		word(b, op(re_op_capture_straight), u64(r))
		return
	}
	word(b, op(re_op_capture), u64(r))
	restore_word(b, r)
}

@(private="file")
reads_open_group :: proc(n: ^Ir, closed: []bool) -> bool {
	for k in n.kids { if reads_open_group(k, closed) { return true } }
	if n.kind == .Group { closed[n.group] = true }
	if n.kind == .Reference { for g in n.refs { if !closed[g] { return true } } }
	return false
}

@(private="file")
emit :: proc(b: ^Builder, n: ^Ir, follow: Re_Follow, back: bool) {
	if b.floor != 0 { return }
	switch n.kind {
	case .Empty:
	case .Never: word(b, op(re_op_fail))
	case .Text, .Set, .Points:
		if back { emit_step_back(b, n) }
		emit_single(b, n)
		if back { emit_step_back(b, n) }
	case .Words: emit_words(b, n)
	case .Seq:
		if back {
			#reverse for k in n.kids { emit(b, k, FULL, true) }
			return
		}
		follows := make_list(Re_Follow, len(n.kids))
		next := follow
		#reverse for k, i in n.kids {
			follows[i] = next
			next = follow_through(k, next)
		}
		for k, i in n.kids { emit(b, k, follows[i], false) }
	case .Alt: emit_alt(b, n, follow, back)
	case .Group:
		emit_capture(b, 2 * int(n.group) + int(back))
		emit(b, n.kids[0], follow, back)
		emit_capture(b, 2 * int(n.group) + int(!back))
	case .Repeat: emit_repeat(b, n, follow, back)
	case .Look: emit_look(b, n)
	case .Line_Start:
		if n.multiline {
			word(b, sized(b, re_op_line_start(u8, true), re_op_line_start(u16, true)))
		} else {
			word(b, sized(b, re_op_line_start(u8, false), re_op_line_start(u16, false)))
		}
	case .Line_End:
		if n.multiline {
			word(b, sized(b, re_op_line_end(u8, true), re_op_line_end(u16, true)))
		} else {
			word(b, sized(b, re_op_line_end(u8, false), re_op_line_end(u16, false)))
		}
	case .Word_Boundary:
		word(b, sized(b, re_op_word_boundary(u8, false, false), n.fold ? re_op_word_boundary(u16, false, true) : re_op_word_boundary(u16, false, false)))
	case .Not_Word_Boundary:
		word(b, sized(b, re_op_word_boundary(u8, true, false), n.fold ? re_op_word_boundary(u16, true, true) : re_op_word_boundary(u16, true, false)))
	case .Reference:
		if len(n.refs) == 1 && !n.fold && !b.unicode && !back {
			word(b, sized(b, re_op_simple_reference(u8), re_op_simple_reference(u16)), u64(2 * n.refs[0]))
			return
		}
		flags := n.fold ? RE_REF_FOLD : 0
		if b.unicode { flags |= RE_REF_UNICODE }
		if back { flags |= RE_REF_BEHIND }
		word(b, sized(b, re_op_reference(u8), re_op_reference(u16)), flags, u64(len(n.refs)))
		for g in n.refs { if b.floor != 0 { return }; word(b, u64(g)) }
	}
}

@(private="file")
emit_jump :: proc(b: ^Builder, to: Label) {
	word(b, op(re_op_jump))
	label_word(b, to)
}

@(private="file")
is_full_set :: proc(b: ^Builder, bits: Re_Bits) -> bool {
	full := FULL_BITS
	if !b.wide { full[4] = END_BIT }
	return bits & full == full
}

@(private="file")
emit_choice :: proc(b: ^Builder, x, y: Re_Bits, to_x, to_y: Label, repeats := false) {
	if disjoint(x, y) {
		word(b, repeats ? sized(b, re_op_branch(u8, true), re_op_branch(u16, true)) : sized(b, re_op_branch(u8, false), re_op_branch(u16, false)))
	} else if is_full_set(b, x) {
		word(b, op(re_op_split))
	} else if is_full_set(b, y) {
		word(b, sized(b, re_op_split_if(u8), re_op_split_if(u16)))
	} else {
		word(b, sized(b, re_op_choose(u8), re_op_choose(u16)))
		label_word(b, to_x)
		label_word(b, to_y)
		bits_word(b, x)
		bits_word(b, y)
		return
	}
	split := is_full_set(b, x) && !disjoint(x, y)
	label_word(b, to_x)
	label_word(b, to_y)
	if !split { bits_word(b, x) }
}

@(private="file")
emit_alt :: proc(b: ^Builder, n: ^Ir, follow: Re_Follow, back: bool) {
	b.straight = false
	count := len(n.kids)
	firsts := make_list(Re_Bits, count)
	labels := make_list(Label, count)
	for k, i in n.kids {
		firsts[i] = back ? FULL_BITS : follow_through(k, follow).bits
		labels[i] = new_label(b)
	}
	done := new_label(b)
	rest := make_list(Re_Bits, count + 1)
	#reverse for f, i in firsts { rest[i] = rest[i + 1] | f }
	dispatched := count > 2 && !back && !b.quick && emit_dispatch(b, firsts, labels)
	for k, i in n.kids {
		if !dispatched && i + 1 < count {
			next := i + 2 == count ? labels[i + 1] : new_label(b)
			emit_choice(b, firsts[i], rest[i + 1], labels[i], next)
			place(b, labels[i])
			emit(b, k, follow, back)
			emit_jump(b, done)
			if next != labels[i + 1] { place(b, next) }
			continue
		}
		place(b, labels[i])
		emit(b, k, follow, back)
		if i + 1 < count { emit_jump(b, done) }
	}
	place(b, done)
	emit_memo(b, new_memo(b))
}

@(private="file")
emit_switch :: proc(b: ^Builder, firsts: []Re_Bits, labels: []Label) -> bool {
	limit := b.wide ? RE_SWITCH_BYTES / 2 : RE_SWITCH_BYTES
	units: [RE_SWITCH_BYTES]u16
	targets: [RE_SWITCH_BYTES]Label
	n := 0
	for &f, i in firsts {
		words := ([^]u64)(&f)
		if words[4] != 0 { return false }
		for base in 0 ..< 4 {
			for rest := words[base]; rest != 0; rest &= rest - 1 {
				unit := u16(base << 6) + u16(intrinsics.count_trailing_zeros(rest))
				for known in units[:n] { if known == unit { return false } }
				if n == limit { return false }
				units[n], targets[n] = unit, labels[i]
				n += 1
			}
		}
	}
	if n == 0 { return false }
	for &unit in units[n:limit] { unit = units[0] }
	word(b, sized(b, re_op_switch(u8), re_op_switch(u16)))
	bytes: [RE_SWITCH_BYTES]u8
	for unit, i in units[:limit] { if b.wide { (^[RE_SWITCH_BYTES / 2]u16)(&bytes)[i] = unit } else { bytes[i] = u8(unit) } }
	words := transmute([2]u64)bytes
	word(b, words[0], words[1])
	for target in targets[:n] { label_word(b, target) }
	return true
}

@(private="file")
emit_dispatch :: proc(b: ^Builder, firsts: []Re_Bits, labels: []Label) -> bool {
	if emit_switch(b, firsts, labels) { return true }
	if len(firsts) > 64 { return false }
	Target :: struct { mask: u64, label: Label }
	targets: [dynamic]Target
	append_one(&targets, Target{0, b.fail_label})
	table := make_list(u8, RE_END_INDEX + 1)
	selective := false
	masks: [RE_END_INDEX + 1]u64
	for f, i in firsts {
		for w, base in f {
			for rest := u64(w); rest != 0; rest &= rest - 1 { masks[base << 6 + int(intrinsics.count_trailing_zeros(rest))] |= 1 << uint(i) }
		}
	}
	for &entry, index in table {
		mask := masks[index]
		if index > 0 && mask == masks[index - 1] { entry = table[index - 1]; continue }
		if int(intrinsics.count_ones(mask)) < len(firsts) { selective = true }
		found := -1
		for t, i in targets { if t.mask == mask { found = i; break } }
		if found < 0 {
			found = len(targets)
			if found > 255 { return false }
			append_one(&targets, Target{mask, new_label(b)})
		}
		entry = u8(found)
	}
	if !selective { return false }
	word(b, sized(b, re_op_dispatch(u8), re_op_dispatch(u16)))
	data_word(b, add_data(b, table, 1))
	for t in targets { label_word(b, t.label) }
	for i := 1; i < len(targets); i += 1 {
		t := targets[i]
		first := int(intrinsics.count_trailing_zeros(t.mask))
		rest := t.mask & (t.mask - 1)
		if rest == 0 {
			b.labels[t.label] = -1 - int(labels[first])
			continue
		}
		place(b, t.label)
		next := Label(-1)
		if rest & (rest - 1) == 0 {
			next = labels[int(intrinsics.count_trailing_zeros(rest))]
		} else {
			for other in targets { if other.mask == rest { next = other.label; break } }
			if next < 0 {
				next = new_label(b)
				append_one(&targets, Target{rest, next})
			}
		}
		word(b, op(re_op_split))
		label_word(b, labels[first])
		label_word(b, next)
	}
	return true
}

@(private="file")
always_captures :: proc(n: ^Ir) -> int {
	#partial switch n.kind {
	case .Group: return 1 + always_captures(n.kids[0])
	case .Seq:
		total := 0
		for k in n.kids { total += always_captures(k) }
		return total
	}
	return 0
}

@(private="file")
emit_clear :: proc(b: ^Builder, n: ^Ir, clears: bool) {
	if !clears { return }
	word(b, op(re_op_save(true)), u64(2 * n.groups_from), u64(2 * n.groups_to))
	restore_word(b, 2 * int(n.groups_from), 2 * int(n.groups_to - n.groups_from))
}

@(private="file")
new_register :: proc(b: ^Builder, count := 1) -> int {
	b.n_regs += count
	return b.n_regs - count
}

@(private="file")
MEMO_MAX :: 4096

@(private="file")
new_memo :: proc(b: ^Builder) -> int {
	ids := b.counter < 0 ? 1 : b.counts
	if !b.guarded || b.unmemoized > 0 || b.n_memo + ids > MEMO_MAX { return -1 }
	b.n_memo += ids
	return b.n_memo - ids
}

@(private="file")
emit_memo :: proc(b: ^Builder, id: int) {
	if id < 0 { return }
	counted := b.counter >= 0
	word(b, counted ? sized(b, re_op_memo(u8, true, false), re_op_memo(u16, true, false)) : sized(b, re_op_memo(u8, false, false), re_op_memo(u16, false, false)), u64(id))
	append_one(&b.memo_words, len(b.code))
	word(b, 0)
	if counted { word(b, u64(b.counter), u64(b.counts - 1)) }
	word(b, counted ? sized(b, re_op_memo_failed(u8, true), re_op_memo_failed(u16, true)) : sized(b, re_op_memo_failed(u8, false), re_op_memo_failed(u16, false)))
}

@(private="file")
emit_run_memo :: proc(b: ^Builder, n: ^Ir) {
	b.run.word = -1
	kid := n.kids[0]
	points := kid.kind == .Points && kid.closed && n.greedy && n.min == 0
	if !b.guarded || b.counter >= 0 || n.leading || n.max != RE_INFINITY || !is_unit(kid) && !points { return }
	id := new_memo(b)
	if id < 0 { return }
	set := points ? re_set_of(..kid.set) : unit_ranges(kid) or_else nil
	word(b, sized(b, re_op_memo(u8, false, true), re_op_memo(u16, false, true)), u64(id))
	append_one(&b.memo_words, len(b.code))
	word(b, 0)
	data_word(b, add_class(b, set[:]))
	word(b, u64(n.min))
	b.run = {len(b.code), new_label(b)}
	word(b, u64(Re_Run.Lazy))
	label_word(b, b.run.target)
	word(b, sized(b, re_op_memo_failed_run(u8), re_op_memo_failed_run(u16)))
}

@(private="file")
place_run :: proc(b: ^Builder, kind: Re_Run) {
	if b.run.word < 0 { return }
	b.code[b.run.word] = u64(kind)
	place(b, b.run.target)
	b.run.word = -1
}

@(private="file")
with_unit_runs :: proc(n: ^Ir, follow: Re_Follow) -> ^Ir {
	alt := n.kids[0]
	if alt.kind != .Alt || n.max != RE_INFINITY || n.min > 1 || follow.accept && !n.greedy { return n }
	inside := Re_Follow{bits = follow_through(alt, follow).bits | follow.bits}
	kids: []^Ir
	for k, i in alt.kids {
		if !is_unit(k) && !(k.kind == .Points && k.closed) { continue }
		others := follow.accept ? {} : follow.bits
		for other, j in alt.kids { if i != j { others |= follow_through(other, inside).bits } }
		if !disjoint(k.first.bits, others) { continue }
		run := new_ir(.Repeat)
		run.kids = clone_list([]^Ir{k})
		run.min, run.max, run.greedy, run.possessive = 1, RE_INFINITY, true, true
		run.first, run.min_len, run.max_len, run.size = k.first, 1, RE_INFINITY, k.size + 12
		if kids == nil { kids = clone_list(alt.kids) }
		kids[i] = run
	}
	if kids == nil { return n }
	changed := new(Ir)
	changed^ = alt^
	changed.kids = kids
	loop := new(Ir)
	loop^ = n^
	loop.kids = clone_list([]^Ir{changed})
	return loop
}

@(private="file")
emit_repeat :: proc(b: ^Builder, n: ^Ir, follow: Re_Follow, back: bool) {
	n := back ? n : with_unit_runs(n, follow)
	kid := n.kids[0]
	if !back { emit_run_memo(b, n) }
	if !back && emit_unit_repeat(b, n, follow) {
		if n.min != n.max && !n.possessive && (kid.kind == .Points || !follow.accept && !disjoint(kid.first.bits, follow.bits)) { emit_memo(b, new_memo(b)) }
		return
	}
	nullable := kid.min_len == 0
	clears := n.groups_to > n.groups_from && (b.has_references || always_captures(kid) != int(n.groups_to - n.groups_from))
	body := back ? FULL_BITS : follow_through(kid, follow).bits
	exit_bits := back ? FULL_BITS : follow.bits
	inside := back ? FULL : Re_Follow{bits = body | exit_bits}
	exit := new_label(b)
	b.straight = false

	choose :: proc(b: ^Builder, greedy: bool, body, exit_bits: Re_Bits, enter, exit: Label, repeats := false) {
		if greedy { emit_choice(b, body, exit_bits, enter, exit, repeats) } else { emit_choice(b, exit_bits, body, exit, enter, repeats) }
	}

	if unrolls(n) {
		last := new_label(b)
		for i in 0 ..< n.min {
			if i + 1 == n.min { place(b, last) }
			if i > 0 || (i + 1 == n.min && n.max == RE_INFINITY) { emit_clear(b, n, clears) }
			emit(b, kid, inside, back)
		}
		position := nullable ? new_register(b) : -1
		optional :: proc(b: ^Builder, n, kid: ^Ir, inside: Re_Follow, back, clears: bool, position: int) {
			emit_clear(b, n, clears)
			if position >= 0 { emit_capture(b, position) }
			emit(b, kid, inside, back)
			if position >= 0 { word(b, op(re_op_progress(false)), u64(position)) }
		}
		if n.max == RE_INFINITY {
			head := new_memo(b)
			emit_memo(b, head)
			if n.min > 0 && !nullable {
				choose(b, n.greedy, body, exit_bits, last, exit, true)
			} else {
				enter := new_label(b)
				choose(b, n.greedy, body, exit_bits, enter, exit)
				place(b, enter)
				optional(b, n, kid, inside, back, clears, position)
				emit_memo(b, head)
				choose(b, n.greedy, body, exit_bits, enter, exit, true)
			}
		} else {
			for _ in n.min ..< n.max {
				enter := new_label(b)
				emit_memo(b, new_memo(b))
				choose(b, n.greedy, body, exit_bits, enter, exit)
				place(b, enter)
				optional(b, n, kid, inside, back, clears, position)
			}
		}
		place(b, exit)
		return
	}

	counter := new_register(b)
	position := nullable ? new_register(b) : -1
	word(b, op(re_op_counter_zero), u64(counter))
	restore_word(b, counter)
	word(b, nullable ? u64(n.min) : 0)
	loop := here(b)
	nested := b.counter >= 0
	if nested { b.unmemoized += 1 } else { b.counter, b.counts = counter, int(n.max == RE_INFINITY ? add_length(n.min, 1) : n.max) + 1 }
	defer if nested { b.unmemoized -= 1 } else { b.counter = -1 }
	emit_memo(b, new_memo(b))
	enter := new_label(b)
	word(b, op(n.greedy ? re_op_counter_loop(true) : re_op_counter_loop(false)), u64(counter))
	restore_word(b, counter)
	word(b, u64(n.min), n.max == RE_INFINITY ? max(u64) : u64(n.max))
	label_word(b, enter)
	label_word(b, exit)
	word(b, op(re_op_counter_enter))
	place(b, enter)
	emit_clear(b, n, clears)
	if nullable { emit_capture(b, position) }
	emit(b, kid, inside, back)
	if nullable { word(b, op(re_op_progress(true)), u64(position), u64(counter), u64(n.min)) }
	emit_jump(b, loop)
	place(b, exit)
}

@(private="file")
emit_unit_repeat :: proc(b: ^Builder, n: ^Ir, follow: Re_Follow) -> bool {
	kid := n.kids[0]
	limit := n.max == RE_INFINITY ? u64(max(u32)) : u64(n.max)
	exclusive := n.possessive || follow.accept || disjoint(kid.first.bits, follow.bits)
	if !exclusive && n.min != n.max { b.straight = false }
	if kid.kind == .Points {
		whole := kid.closed && n.min <= 1 && n.max == RE_INFINITY
		if !n.greedy { return whole && n.min == 0 && follow.bits[4] & WIDE_BIT == 0 && emit_lazy(b, n, follow, exclusive) }
		if n.min == n.max { return false }
		if whole {
			s := classify_members(b, kid)
			word(b, unit_op(b, s.kind, exclusive ? .Span : .Span_Push_Points))
			scan_word(b, s)
		} else {
			b.straight = false
			word(b, op(re_op_span_push(u16, .Points, true)))
			data_word(b, add_class(b, kid.set))
		}
		word(b, u64(n.min), limit)
		if whole && exclusive { place_run(b, .Exclusive); return true }
		skip_word(b, n)
		bits_word(b, follow.accept ? FULL_BITS : follow.bits)
		place_run(b, .Greedy_Points)
		word(b, op(re_op_span_retry(u16, true)))
		bits_word(b, follow.accept ? FULL_BITS : follow.bits)
		return true
	}
	if !is_unit(kid) { return false }
	s := classify_members(b, kid)
	if n.min == n.max {
		word(b, unit_op(b, s.kind, .Repeat))
		scan_word(b, s)
		word(b, u64(n.min))
		return true
	}
	if !n.greedy {
		if n.max != RE_INFINITY { return false }
		if n.min > 0 {
			word(b, unit_op(b, s.kind, .Repeat))
			scan_word(b, s)
			word(b, u64(n.min))
		}
		return emit_lazy(b, n, follow, exclusive)
	}
	if exclusive && n.min == 0 && n.max == 1 {
		word(b, unit_op(b, s.kind, .Optional))
		scan_word(b, s)
		return true
	}
	word(b, unit_op(b, s.kind, exclusive ? .Span : .Span_Push))
	scan_word(b, s)
	word(b, u64(n.min), limit)
	if exclusive {
		if n.leading && !follow.accept {
			word(b, op(re_op_skip))
			skip_word(b, n)
		}
		place_run(b, .Exclusive)
		return true
	}
	skip_word(b, n)
	bits_word(b, follow.bits)
	place_run(b, .Greedy)
	word(b, sized(b, re_op_span_retry(u8, false), re_op_span_retry(u16, false)))
	bits_word(b, follow.bits)
	return true
}

@(private="file")
emit_lazy :: proc(b: ^Builder, n: ^Ir, follow: Re_Follow, exclusive: bool) -> bool {
	kid := n.kids[0]
	s: Scan
	members: Re_Set
	if b.wide {
		members = kid.kind == .Points ? re_set_of(..kid.set) : (unit_ranges(kid) or_else nil)
		stop := re_set_invert(members)
		append_list(&stop, bits_ranges(b, follow.bits)[:])
		re_set_normalize(&stop)
		s = classify(b, stop)
	} else { s = classify_bits(~kid.first.bits | follow.bits) }
	word(b, unit_op(b, s.kind, .Lazy))
	scan_word(b, s)
	bits_word(b, follow.bits)
	if exclusive { bits_word(b, {}) } else if b.wide { data_word(b, add_class(b, members[:])) } else { bits_word(b, kid.first.bits) }
	skip_word(b, n)
	word(b, unit_op(b, s.kind, .Lazy_Resume))
	place_run(b, .Lazy)
	return true
}

@(private="file")
has_reference :: proc(n: ^Ir) -> bool {
	if n.kind == .Reference { return true }
	for k in n.kids { if has_reference(k) { return true } }
	return false
}

@(private="file")
has_points :: proc(n: ^Ir) -> bool {
	if n.kind == .Points { return true }
	for k in n.kids { if has_points(k) { return true } }
	return false
}

@(private="file")
repeats_capture :: proc(n: ^Ir) -> bool {
	if n.kind == .Repeat && n.groups_to > n.groups_from { return true }
	for k in n.kids { if repeats_capture(k) { return true } }
	return false
}

@(private="file")
emit_look :: proc(b: ^Builder, n: ^Ir) {
	kid := n.kids[0]
	if is_unit(kid) {
		s := classify_members(b, kid)
		which: Unit_Op = n.behind ? (n.negated ? .Peek_Behind_Not : .Peek_Behind) : (n.negated ? .Peek_Not : .Peek)
		word(b, unit_op(b, s.kind, which))
		scan_word(b, s)
		return
	}
	b.straight = false
	fixed := n.behind && kid.min_len == kid.max_len && !has_reference(kid) && !has_points(kid) && !repeats_capture(kid)
	r := new_register(b, 2)
	if n.behind { b.unmemoized += 1 }
	defer if n.behind { b.unmemoized -= 1 }
	if n.groups_to > n.groups_from {
		word(b, op(re_op_save(false)), u64(2 * n.groups_from), u64(2 * n.groups_to))
		restore_word(b, 2 * int(n.groups_from), 2 * int(n.groups_to - n.groups_from))
	}
	after := new_label(b)
	if n.negated {
		word(b, op(re_op_refute_begin), u64(r))
		label_word(b, after)
	} else {
		word(b, op(re_op_look_begin), u64(r))
	}
	if fixed && kid.min_len > 0 { word(b, op(re_op_step_back), u64(int(kid.min_len) * unit_size(b))) }
	accept := Re_Follow{bits = FULL_BITS, accept = true}
	emit(b, kid, accept, n.behind && !fixed)
	word(b, op(n.negated ? re_op_refute_end : re_op_look_end), u64(r))
	place(b, after)
}

@(private="file")
Heads :: struct { sets: [HEADS]Re_Bits, units, masks: [HEADS]u16, single: [HEADS]bool, count: int, exact: bool }

@(private="file")
HEADS :: 4

@(private="file")
heads :: proc(b: ^Builder, n: ^Ir, h: ^Heads) {
	switch n.kind {
	case .Empty, .Look, .Line_Start, .Line_End, .Word_Boundary, .Not_Word_Boundary:
	case .Never, .Reference, .Words: h.exact = false
	case .Text:
		for unit, i in n.units {
			if h.count == HEADS { h.exact = false; return }
			add_unit(&h.sets[h.count], unit, n.masks[i])
			h.units[h.count], h.masks[h.count], h.single[h.count] = unit, n.masks[i], true
			h.count += 1
		}
	case .Set, .Points:
		if h.count == HEADS { h.exact = false; return }
		h.sets[h.count] = n.first.bits
		h.count += 1
		h.exact = n.kind == .Set
	case .Group: heads(b, n.kids[0], h)
	case .Seq: for k in n.kids { if !h.exact { return }; heads(b, k, h) }
	case .Alt:
		merged := Heads{exact = true}
		heads(b, n.kids[0], &merged)
		for k in n.kids[1:] {
			text := leading_text(k)
			if text != nil && (k == text || len(text.units) >= HEADS) {
				length := len(text.units)
				merged.exact &= k == text && length == merged.count
				merged.count = min(merged.count, length)
				for i in 0 ..< merged.count {
					unit, mask := text.units[i], text.masks[i]
					add_unit(&merged.sets[i], unit, mask)
					merged.single[i] &= merged.units[i] == unit && merged.masks[i] == mask
				}
				continue
			}
			other := Heads{exact = true}
			heads(b, k, &other)
			merged.exact &= other.exact && other.count == merged.count
			merged.count = min(merged.count, other.count)
			for i in 0 ..< merged.count {
				merged.sets[i] |= other.sets[i]
				merged.single[i] &= other.single[i] && merged.units[i] == other.units[i] && merged.masks[i] == other.masks[i]
			}
		}
		append_heads(h, merged)
	case .Repeat:
		kid := Heads{exact = true}
		heads(b, n.kids[0], &kid)
		for _ in 0 ..< min(n.min, i32(HEADS)) {
			append_heads(h, kid)
			if !h.exact { return }
		}
		h.exact = n.min == n.max && n.min <= i32(HEADS)
	}
}

@(private="file")
append_heads :: proc(h: ^Heads, tail: Heads) {
	for i in 0 ..< tail.count {
		if h.count == HEADS { h.exact = false; return }
		h.sets[h.count] = tail.sets[i]
		h.units[h.count], h.masks[h.count], h.single[h.count] = tail.units[i], tail.masks[i], tail.single[i]
		h.count += 1
	}
	h.exact = tail.exact
}

@(private="file")
COMMON_LETTERS :: u64(1 << ('e' - 64) | 1 << ('t' - 64) | 1 << ('a' - 64) | 1 << ('o' - 64) | 1 << ('i' - 64) | 1 << ('n' - 64) | 1 << ('s' - 64) | 1 << ('r' - 64))
@(private="file")
LOWER_LETTERS :: u64(0x07ff_fffe_0000_0000)
@(private="file")
PRINTABLE_LOW :: u64(0x77ff_f384_0000_0400)
@(private="file")
PRINTABLE_HIGH :: u64(0x07ff_fffe_87ff_fffe)

@(private="file")
frequency :: proc(bits: Re_Bits) -> int {
	total := bits[4] & WIDE_BIT != 0 ? 40 : 0
	bits := bits
	for w, i in bits[:4] {
		common := w & (i == 0 ? 1 << ' ' : i == 1 ? COMMON_LETTERS : 0)
		letters := w & (i == 1 ? LOWER_LETTERS : 0) &~ common
		printable := w & (i == 0 ? PRINTABLE_LOW : i == 1 ? PRINTABLE_HIGH : 0) &~ common &~ letters
		total += int(60 * intrinsics.count_ones(common) + 18 * intrinsics.count_ones(letters) + 5 * intrinsics.count_ones(printable))
		total += int(intrinsics.count_ones(w &~ common &~ letters &~ printable))
	}
	return total
}

@(private="file")
only_at_start :: proc(n: ^Ir, multiline: bool) -> bool {
	#partial switch n.kind {
	case .Line_Start: return !n.multiline || multiline
	case .Seq, .Group: return only_at_start(n.kids[0], multiline)
	case .Repeat: return n.min > 0 && only_at_start(n.kids[0], multiline)
	case .Alt:
		for k in n.kids { if !only_at_start(k, multiline) { return false } }
		return true
	}
	return false
}

@(private="file")
rare_pair :: proc(n: ^Ir) -> (pair: Re_Pair, common: int) {
	pair.last = u32(len(n.units) - 1)
	least: [2]int = {max(int), max(int)}
	for unit, i in n.units {
		bits: Re_Bits
		add_unit(&bits, unit, n.masks[i])
		count := frequency(bits)
		if count >= least[1] { continue }
		at := 1
		if count < least[0] {
			at = 0
			least[1] = least[0]
			pair.offsets[1], pair.values[1], pair.masks[1] = pair.offsets[0], pair.values[0], pair.masks[0]
		}
		least[at] = count
		pair.offsets[at], pair.values[at], pair.masks[at] = u32(i), unit, n.masks[i]
	}
	if len(n.units) == 1 { pair.offsets[1], pair.values[1], pair.masks[1] = pair.offsets[0], pair.values[0], pair.masks[0] }
	return pair, least[0]
}

@(private="file")
rarest_text :: proc(n: ^Ir, text: ^^Ir, common: ^int) {
	#partial switch n.kind {
	case .Text: if _, count := rare_pair(n); count < common^ && len(n.units) <= RE_TEXT_MAX { text^, common^ = n, count }
	case .Seq, .Group: for k in n.kids { rarest_text(k, text, common) }
	case .Repeat: if n.min > 0 { rarest_text(n.kids[0], text, common) }
	}
}

@(private="file")
add_text :: proc(b: ^Builder, n: ^Ir) -> int {
	text := Re_Text{length = u32(len(n.units))}
	text.pair, _ = rare_pair(n)
	at := add_data(b, slice.bytes_from_ptr(&text, size_of(text)), 8)
	if len(n.units) > 2 && !b.wide {
		add_data(b, unit_bytes(b, n.units), 1)
		add_data(b, unit_bytes(b, n.masks), 1)
	}
	return at
}

@(private="file")
emit_require :: proc(b: ^Builder, root: ^Ir) {
	text: ^Ir
	common := frequency(root.first.bits | root.first.through) / 4
	rarest_text(root, &text, &common)
	if text == nil { return }
	h := Heads{exact = true}
	heads(b, root, &h)
	for single in h.single[:h.count] { if single { return } }
	word(b, op(b.wide ? re_op_require(u16) : re_op_require(u8)))
	data_word(b, add_text(b, text))
}

@(private="file")
emit_direct :: proc(b: ^Builder, n: ^Ir) -> (direct: Re_Direct, operand: int) {
	if b.wide || b.guarded { return .None, 0 }
	#partial switch n.kind {
	case .Set: return .Unit, add_narrow_class(b, set_bits(n.set))
	case .Repeat:
		if n.greedy && n.min == 1 && n.max == RE_INFINITY && is_unit(n.kids[0]) { return .Run, add_narrow_class(b, n.kids[0].first.bits) }
	case .Text:
		if len(n.units) > RE_TEXT_MAX { break }
		return .Text, add_text(b, n)
	}
	return .None, 0
}

@(private="file")
past_start :: proc(n: ^Ir) -> ^Ir {
	#partial switch n.kind {
	case .Line_Start: return n.multiline ? n : new_ir(.Never)
	case .Seq, .Alt, .Group, .Repeat:
	case: return n
	}
	kept := make_list(^Ir, len(n.kids))
	count, changed := 0, false
	for k in n.kids {
		kid := past_start(k)
		changed |= kid != k
		if kid.kind != .Never { kept[count] = kid; count += 1; continue }
		if n.kind != .Alt { return n.kind == .Repeat && n.min == 0 ? new_ir(.Empty) : kid }
	}
	if !changed { return n }
	if count == 0 { return new_ir(.Never) }
	copy := new_ir(n.kind)
	copy^ = n^
	copy.kids = kept[:count]
	return copy
}

@(private="file")
Tail :: struct { run: ^Ir, before, after: i32, ended: bool }

@(private="file")
PRINTABLE :: [2]u64{0xffff_ffff_0000_0000, 0x7fff_ffff_ffff_ffff}

@(private="file")
tail_of :: proc(n: ^Ir, t: ^Tail) -> bool {
	#partial switch n.kind {
	case .Line_End:
		if !t.ended { t.ended = !n.multiline }
		return t.ended
	case .Group: return tail_of(n.kids[0], t)
	case .Seq:
		#reverse for k in n.kids { if !tail_of(k, t) { return false } }
		return true
	}
	if n.max_len == 0 { return true }
	if !t.ended { return false }
	if n.max_len < RE_INFINITY {
		t.before = add_length(t.before, n.max_len)
		return true
	}
	if n.kind != .Repeat || t.run != nil || !is_unit(n.kids[0]) { return false }
	bits := n.kids[0].first.bits
	if bits[0] & PRINTABLE[0] == PRINTABLE[0] && bits[1] & PRINTABLE[1] == PRINTABLE[1] { return false }
	t.run, t.after, t.before = n.kids[0], t.before, 0
	return true
}

@(private="file")
emit_tail :: proc(b: ^Builder, root: ^Ir) {
	t: Tail
	if !tail_of(root, &t) || !t.ended || add_length(t.before, t.after) >= RE_INFINITY / 2 { return }
	if t.run == nil {
		word(b, op(re_op_near_end), u64(int(t.before) * unit_size(b)))
		return
	}
	word(b, sized(b, re_op_near_last_run(u8), re_op_near_last_run(u16)))
	set := unit_ranges(t.run) or_else nil
	data_word(b, b.wide ? add_class(b, set[:]) : add_narrow_class(b, t.run.first.bits))
	word(b, u64(int(t.before) * unit_size(b)), u64(int(t.after) * unit_size(b)))
}

@(private="file")
emit_scan :: proc(b: ^Builder, root: ^Ir, body: Label) {
	if only_at_start(root, false) { return }
	root := root
	b.shortened ||= b.quick
	if !b.quick {
		later := past_start(root)
		if later == root { emit_tail(b, root) }
		emit_require(b, root)
		if later != root {
			if later.kind == .Never { return }
			analyze(b, later)
			root = later
			next := new_label(b)
			word(b, op(re_op_first_start))
			label_word(b, next)
			label_word(b, body)
			word(b, sized(b, re_op_advance(u8), re_op_advance(u16)))
			place(b, next)
			emit_tail(b, root)
		}
	}
	min_bytes := u64(min(i64(root.min_len) * i64(unit_size(b)), i64(max(i32))))
	h := Heads{exact = true}
	if !b.quick { heads(b, root, &h) }
	first := root.first.bits | root.first.through
	if h.count == 0 {
		h.count = 1
		h.sets[0] = first
	}
	kind := Re_Scan_Kind.Always
	operand := Scan{}
	data := -1
	best: [2]int = {-1, -1}
	for i in 0 ..< h.count {
		if !h.single[i] { continue }
		if best[0] < 0 || frequency(h.sets[i]) < frequency(h.sets[best[0]]) {
			best = {i, best[0]}
		} else if best[1] < 0 || frequency(h.sets[i]) < frequency(h.sets[best[1]]) {
			best[1] = i
		}
	}
	TOO_COMMON :: 700
	if only_at_start(root, true) {
		kind = .Line
	} else if best[1] >= 0 || best[0] > 0 || best[0] == 0 && b.wide {
		if best[1] < 0 { best[1] = best[0] }
		pair: Re_Pair
		for at, i in best {
			pair.offsets[i], pair.values[i], pair.masks[i] = u32(at), h.units[at], h.masks[at]
		}
		pair.last = u32(max(best[0], best[1]))
		kind = .Pair
		data = add_data(b, slice.bytes_from_ptr(&pair, size_of(pair)), 8)
	} else if h.count > 0 {
		operand = b.wide ? classify(b, bits_ranges(b, h.sets[0])) : classify_bits(h.sets[0])
		common := frequency(h.sets[0])
		if common >= TOO_COMMON && !b.wide { operand = {kind = .Always} }
		kind = operand.kind
		if !b.wide && h.count > 1 && kind != .One && common > 60 && frequency(h.sets[1]) < TOO_COMMON {
			kind = .Two_Sets
			for set, i in h.sets[:2] {
				class := Re_Class{bits = set}
				fill_rows(&class)
				at := add_data(b, slice.bytes_from_ptr(&class, RE_NARROW_CLASS))
				if i == 0 { data = at }
			}
		}
	}
	operand.kind = kind
	word(b, scan_op(b, kind, false))
	if data >= 0 { data_word(b, data) } else { scan_word(b, operand) }
	word(b, min_bytes)
	word(b, scan_op(b, kind, true))
}

@(private="file")
scan_op :: proc(b: ^Builder, kind: Re_Scan_Kind, next: bool) -> u64 {
	of_kind :: proc($T: typeid, $K: Re_Scan_Kind, next, points: bool) -> Re_Op {
		when T == u16 { if points { return next ? re_op_scan(T, K, true, true) : re_op_scan(T, K, false, true) } }
		return next ? re_op_scan(T, K, true, false) : re_op_scan(T, K, false, false)
	}
	choose :: proc($T: typeid, kind: Re_Scan_Kind, next, points: bool) -> Re_Op {
		#partial switch kind {
		case .One: return of_kind(T, .One, next, points)
		case .Never: return of_kind(T, .Never, next, points)
		case .Few: return of_kind(T, .Few, next, points)
		case .Inside: return of_kind(T, .Inside, next, points)
		case .Outside: return of_kind(T, .Outside, next, points)
		case .Set: return of_kind(T, .Set, next, points)
		case .Always: return of_kind(T, .Always, next, points)
		case .Line: return of_kind(T, .Line, next, points)
		case .Pair: return of_kind(T, .Pair, next, points)
		case .Two_Sets: when T == u8 { return of_kind(T, .Two_Sets, next, points) }
		}
		unreachable()
	}
	return op(b.wide ? choose(u16, kind, next, b.unicode) : choose(u8, kind, next, false))
}
