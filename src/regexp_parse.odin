package day

import "core:slice"
import "core:unicode/utf8"

Re_Flag :: enum u8 { Has_Indices, Global, Ignore_Case, Multiline, Dot_All, Unicode, Unicode_Sets, Sticky }
Re_Flags :: bit_set[Re_Flag; u8]
RE_FLAG_CHARS :: "dgimsuvy"
RE_INFINITY :: max(i32)
@(private="file") MAX_DEPTH :: 1000
@(private="file") MAX_GROUPS :: 32767

Re_Kind :: enum u8 {
	Empty, Char, Text, Set, Seq, Alt, Group, Repeat, Look, Line_Start, Line_End, Word_Boundary, Not_Word_Boundary, Backref,
}

Re_Node :: struct {
	kind: Re_Kind,
	greedy, behind, negated, ignore_case, multiline: bool,
	char: u32,
	text: []u16,
	set: []Re_Range,
	kids: []^Re_Node,
	min, max: i32,
	group: int,
	groups_from, groups_to: int,
	refs: []int,
	name: string,
}

Re_Name :: struct { name: string, group: int }

Re_Ast :: struct {
	root: ^Re_Node,
	n_groups: int,
	names: []Re_Name,
	has_backrefs: bool,
	depth: int,
}

@(private="file")
Branch :: struct { disjunction, alternative: int }

@(private="file")
Named_Group :: struct { name: string, group: int, hash: u32, path: []Branch }

@(private="file")
Pending_Ref :: struct { node: ^Re_Node, hash: u32, path: []Branch }

@(private="file")
name_hash :: proc(name: string) -> u32 { return hash_bytes(raw_data(name), len(name)) }

@(private="file")
Known_Property :: struct { text: string, equals: int, set: Re_Set }

@(private="file")
Parser :: struct {
	src: []u16,
	i: int,
	unicode, sets, named: bool,
	ignore_case, multiline, dot_all: bool,
	total_groups, n_groups: int,
	depth, max_depth, disjunctions: int,
	stack_floor: uintptr,
	path: [dynamic]Branch,
	groups: [dynamic]Named_Group,
	pending_refs: [dynamic]Pending_Ref,
	properties: [dynamic]Known_Property,
	has_backrefs: bool,
	err: string,
	floor: uintptr,
}

re_parse_flags :: proc "contextless" (text: string) -> (flags: Re_Flags, ok: bool) {
	for c in transmute([]u8)text {
		flag: Re_Flag
		switch c {
		case 'd': flag = .Has_Indices
		case 'g': flag = .Global
		case 'i': flag = .Ignore_Case
		case 'm': flag = .Multiline
		case 's': flag = .Dot_All
		case 'u': flag = .Unicode
		case 'v': flag = .Unicode_Sets
		case 'y': flag = .Sticky
		case: return {}, false
		}
		if flag in flags { return {}, false }
		flags += {flag}
	}
	return flags, !(.Unicode in flags && .Unicode_Sets in flags)
}

re_validate :: proc(pattern, flags: string) -> (message: string, ok: bool) {
	parsed := re_parse_flags(flags) or_else nil
	if parsed == nil && flags != "" { return "Invalid regular expression flags", false }
	_, err := re_parse(re_units_from_wtf8(pattern), parsed)
	return err, err == ""
}

re_units_from_wtf8 :: proc(text: string) -> []u16 {
	out := make([dynamic]u16, 0, len(text))
	for i := 0; i < len(text); {
		b := u32(text[i])
		n := b < 0x80 ? 1 : b < 0xe0 ? 2 : b < 0xf0 ? 3 : 4
		if n == 1 || i + n > len(text) {
			append_one(&out, u16(b))
			i += 1
			continue
		}
		c := b & (0x7f >> uint(n))
		for k in 1 ..< n { c = c << 6 | u32(text[i + k] & 0x3f) }
		i += n
		if c >= 0x10000 {
			append(&out, u16(0xd800 + (c - 0x10000) >> 10), u16(0xdc00 + (c - 0x10000) & 0x3ff))
		} else {
			append_one(&out, u16(c))
		}
	}
	return out[:]
}

re_parse :: proc(src: []u16, flags: Re_Flags) -> (ast: Re_Ast, err: string) {
	p := Parser {
		src = src,
		unicode = .Unicode in flags || .Unicode_Sets in flags,
		sets = .Unicode_Sets in flags,
		ignore_case = .Ignore_Case in flags,
		multiline = .Multiline in flags,
		dot_all = .Dot_All in flags,
		n_groups = 1,
		stack_floor = native_stack_floor() + RE_STACK_SPARE,
	}
	if a := arena_of(context.allocator); a != nil { a.floor = &p.floor }
	defer if a := arena_of(context.allocator); a != nil { a.floor = nil }
	scan_groups(&p)
	if p.total_groups > MAX_GROUPS { return {}, "Too many captures" }
	root, ok := parse_disjunction(&p)
	if ok && p.i < len(src) { ok = fail(&p, src[p.i] == ')' ? "Unmatched ')'" : "Unexpected character") }
	if ok { ok = resolve_refs(&p) }
	if !ok { return {}, p.err }
	ast = {root = root, n_groups = p.n_groups, has_backrefs = p.has_backrefs, depth = p.max_depth}
	names: [dynamic]Re_Name
	for g in p.groups { append_one(&names, Re_Name{g.name, g.group}) }
	ast.names = names[:]
	return ast, ""
}

@(private="file")
fail :: #force_no_inline proc(p: ^Parser, message: string) -> bool {
	if p.err == "" { p.err = message }
	return false
}

@(private="file")
scan_groups :: proc(p: ^Parser) {
	depth := 0
	src := p.src
	p.total_groups = 1
	p.named = p.unicode
	for i := 0; i < len(src); i += 1 {
		switch src[i] {
		case '\\': i += 1
		case '[': if depth == 0 || p.sets { depth += 1 }
		case ']': if depth > 0 { depth -= 1 }
		case '(':
			if depth > 0 { continue }
			if i + 1 < len(src) && src[i + 1] == '?' {
				if i + 3 < len(src) && src[i + 2] == '<' && src[i + 3] != '=' && src[i + 3] != '!' {
					p.total_groups += 1
					p.named = true
				}
			} else {
				p.total_groups += 1
			}
		}
	}
}

@(private="file")
new_node :: proc(kind: Re_Kind) -> ^Re_Node {
	n := new(Re_Node)
	n.kind = kind
	return n
}

@(private="file")
peek :: #force_inline proc(p: ^Parser, ahead := 0) -> u32 {
	return p.i + ahead < len(p.src) ? u32(p.src[p.i + ahead]) : max(u32)
}

@(private="file")
accept :: #force_inline proc(p: ^Parser, c: u32) -> bool {
	if peek(p) != c { return false }
	p.i += 1
	return true
}

@(private="file")
next_char :: proc(p: ^Parser, unicode: bool) -> u32 {
	c := u32(p.src[p.i])
	p.i += 1
	if unicode && c & 0xfc00 == 0xd800 {
		if low := peek(p); low & 0xffff_fc00 == 0xdc00 {
			p.i += 1
			return 0x10000 + (c - 0xd800) << 10 + (low - 0xdc00)
		}
	}
	return c
}

@(private="file")
is_digit :: #force_inline proc "contextless" (c: u32) -> bool { return c - '0' < 10 }

@(private="file")
is_letter :: #force_inline proc "contextless" (c: u32) -> bool { return (c | 32) - 'a' < 26 }

@(private="file")
is_syntax_char :: proc "contextless" (c: u32) -> bool {
	switch c {
	case '^', '$', '\\', '.', '*', '+', '?', '(', ')', '[', ']', '{', '}', '|': return true
	}
	return false
}

@(private="file")
require_room :: #force_inline proc(p: ^Parser) -> bool { return p.floor == 0 || fail(p, "Regular expression too large") }

@(private="file")
go_deeper :: proc(p: ^Parser) -> bool {
	probe: u8 = ---
	if p.depth == MAX_DEPTH || uintptr(&probe) < p.stack_floor { return fail(p, "Regular expression too large") }
	p.depth += 1
	p.max_depth = max(p.max_depth, p.depth)
	return true
}

@(private="file")
parse_disjunction :: proc(p: ^Parser) -> (node: ^Re_Node, ok: bool) {
	if !go_deeper(p) { return }
	defer p.depth -= 1
	p.disjunctions += 1
	append_one(&p.path, Branch{p.disjunctions, 0})
	defer pop(&p.path)
	level := len(p.path) - 1
	first := parse_alternative(p) or_return
	if peek(p) != '|' { return first, true }
	kids: [dynamic]^Re_Node
	append_one(&kids, first)
	for accept(p, '|') {
		p.path[level].alternative += 1
		append_one(&kids, parse_alternative(p) or_return)
	}
	node = new_node(.Alt)
	node.kids = kids[:]
	return node, true
}

@(private="file", rodata)
PLAIN_UNITS := [2]u64{~u64(1 << '$' | 1 << '(' | 1 << ')' | 1 << '*' | 1 << '+' | 1 << '.' | 1 << '?'), ~u64(0xf << ('[' - 64) | 7 << ('{' - 64))}
@(private="file")
FOLDS_WIDE :: u64(1 << ('k' - 64) | 1 << ('K' - 64) | 1 << ('s' - 64) | 1 << ('S' - 64))

@(private="file")
plain_text :: proc(p: ^Parser) -> []u16 {
	plain := PLAIN_UNITS
	if p.ignore_case && p.unicode { plain[1] &~= FOLDS_WIDE }
	rest := p.src[p.i:]
	n := 0
	for n < len(rest) && (rest[n] < 128 ? plain[rest[n] >> 6] >> (rest[n] & 63) & 1 != 0 : !p.ignore_case && rest[n] & 0xf800 != 0xd800) { n += 1 }
	if n < len(rest) { switch rest[n] { case '*', '+', '?', '{': n -= 1 } }
	if n <= 0 { return nil }
	p.i += n
	return rest[:n]
}

@(private="file")
parse_alternative :: proc(p: ^Parser) -> (node: ^Re_Node, ok: bool) {
	kids: [dynamic]^Re_Node
	for p.i < len(p.src) && peek(p) != '|' && peek(p) != ')' {
		if text := plain_text(p); text != nil {
			require_room(p) or_return
			node = new_node(.Text)
			node.text, node.ignore_case = text, p.ignore_case
			append_one(&kids, node)
			continue
		}
		append_one(&kids, parse_term(p) or_return)
	}
	switch len(kids) {
	case 0: return new_node(.Empty), true
	case 1: return kids[0], true
	}
	node = new_node(.Seq)
	node.kids = kids[:]
	return node, true
}

@(private="file")
parse_term :: proc(p: ^Parser) -> (node: ^Re_Node, ok: bool) {
	require_room(p) or_return
	groups_from := p.n_groups
	quantifiable := true
	c := peek(p)
	switch c {
	case '^', '$':
		p.i += 1
		node = new_node(c == '^' ? .Line_Start : .Line_End)
		node.multiline = p.multiline
		quantifiable = false
	case '(':
		p.i += 1
		node, quantifiable = parse_group(p) or_return
	case '.':
		p.i += 1
		set := p.dot_all ? re_set_of({0, RE_MAX_CP}) : re_set_of({0, 9}, {11, 12}, {14, 0x2027}, {0x202a, RE_MAX_CP})
		node = set_node(set)
	case '*', '+', '?':
		return nil, fail(p, "Nothing to repeat")
	case '{':
		if p.unicode { return nil, fail(p, "Nothing to repeat") }
		if _, _, valid := parse_braces(p); valid { return nil, fail(p, "Nothing to repeat") }
		p.i += 1
		node = char_node(p, '{')
	case ']', '}':
		if p.unicode { return nil, fail(p, "Lone quantifier brackets") }
		p.i += 1
		node = char_node(p, c)
	case '[':
		p.i += 1
		node = parse_class(p) or_return
	case '\\':
		p.i += 1
		node = parse_atom_escape(p) or_return
		quantifiable = node.kind != .Word_Boundary && node.kind != .Not_Word_Boundary
	case:
		node = char_node(p, next_char(p, p.unicode))
	}
	return parse_quantifier(p, node, quantifiable, groups_from)
}

@(private="file")
parse_quantifier :: proc(p: ^Parser, atom: ^Re_Node, quantifiable: bool, groups_from: int) -> (node: ^Re_Node, ok: bool) {
	lo, hi: i32
	switch peek(p) {
	case '*': lo, hi = 0, RE_INFINITY; p.i += 1
	case '+': lo, hi = 1, RE_INFINITY; p.i += 1
	case '?': lo, hi = 0, 1; p.i += 1
	case '{':
		valid: bool
		start := p.i
		lo, hi, valid = parse_braces(p)
		if !valid {
			p.i = start
			if p.unicode { return nil, fail(p, "Incomplete quantifier") }
			return atom, true
		}
		if p.err != "" { return nil, false }
	case:
		return atom, true
	}
	if !quantifiable { return nil, fail(p, "Nothing to repeat") }
	node = new_node(.Repeat)
	node.min, node.max = lo, hi
	node.greedy = !accept(p, '?')
	node.kids = clone_list([]^Re_Node{atom})
	node.groups_from, node.groups_to = groups_from, p.n_groups
	return node, true
}

@(private="file")
parse_braces :: proc(p: ^Parser) -> (lo, hi: i32, valid: bool) {
	start := p.i
	defer if !valid { p.i = start }
	p.i += 1
	lo_text := p.i
	lo = parse_count(p) or_return
	hi = lo
	lo_end, hi_text, hi_end := p.i, lo_text, p.i
	if accept(p, ',') {
		hi = RE_INFINITY
		hi_text = p.i
		if is_digit(peek(p)) {
			hi, _ = parse_count(p)
			hi_end = p.i
		} else {
			hi_text = -1
		}
	}
	if !accept(p, '}') { return 0, 0, false }
	if hi_text >= 0 && compare_digits(p.src[lo_text:lo_end], p.src[hi_text:hi_end]) > 0 {
		fail(p, "numbers out of order in {} quantifier")
	}
	return lo, hi, true
}

@(private="file")
compare_digits :: proc(a, b: []u16) -> int {
	x, y := a, b
	for len(x) > 1 && x[0] == '0' { x = x[1:] }
	for len(y) > 1 && y[0] == '0' { y = y[1:] }
	if len(x) != len(y) { return len(x) - len(y) }
	for c, i in x { if c != y[i] { return int(c) - int(y[i]) } }
	return 0
}

@(private="file")
parse_count :: proc(p: ^Parser) -> (n: i32, ok: bool) {
	if !is_digit(peek(p)) { return 0, false }
	value := i64(0)
	for is_digit(peek(p)) {
		value = min(value * 10 + i64(peek(p) - '0'), i64(RE_INFINITY))
		p.i += 1
	}
	return i32(value), true
}

@(private="file")
parse_group :: proc(p: ^Parser) -> (node: ^Re_Node, quantifiable: bool, ok: bool) {
	saved_i, saved_m, saved_s := p.ignore_case, p.multiline, p.dot_all
	defer p.ignore_case, p.multiline, p.dot_all = saved_i, saved_m, saved_s
	quantifiable = true
	if accept(p, '?') {
		switch peek(p) {
		case ':':
			p.i += 1
			node = parse_disjunction(p) or_return
		case '=', '!':
			node = new_node(.Look)
			node.negated = peek(p) == '!'
			p.i += 1
			quantifiable = !p.unicode
			parse_look_body(p, node) or_return
		case '<':
			p.i += 1
			if peek(p) == '=' || peek(p) == '!' {
				node = new_node(.Look)
				node.behind = true
				node.negated = peek(p) == '!'
				p.i += 1
				quantifiable = false
				parse_look_body(p, node) or_return
			} else {
				name := parse_group_name(p) or_return
				hash := name_hash(name)
				for g in p.groups {
					if g.hash == hash && g.name == name && !exclusive(g.path, p.path[:]) { return nil, false, fail(p, "Duplicate capture group name") }
				}
				append_one(&p.groups, Named_Group{name, p.n_groups, hash, clone_list(p.path[:])})
				node = parse_capture(p) or_return
			}
		case:
			parse_modifiers(p) or_return
			node = parse_disjunction(p) or_return
		}
	} else {
		node = parse_capture(p) or_return
	}
	if !accept(p, ')') { return nil, false, fail(p, "Unterminated group") }
	return node, quantifiable, true
}

@(private="file")
parse_look_body :: proc(p: ^Parser, node: ^Re_Node) -> bool {
	node.groups_from = p.n_groups
	node.kids = clone_list([]^Re_Node{parse_disjunction(p) or_return})
	node.groups_to = p.n_groups
	return true
}

@(private="file")
parse_capture :: proc(p: ^Parser) -> (node: ^Re_Node, ok: bool) {
	node = new_node(.Group)
	node.group = p.n_groups
	p.n_groups += 1
	node.kids = clone_list([]^Re_Node{parse_disjunction(p) or_return})
	return node, true
}

@(private="file")
exclusive :: proc(a, b: []Branch) -> bool {
	for x, i in a {
		if i >= len(b) || x.disjunction != b[i].disjunction { return false }
		if x.alternative != b[i].alternative { return true }
	}
	return false
}

@(private="file")
parse_modifiers :: proc(p: ^Parser) -> bool {
	on, off: [3]bool
	removing := false
	any := false
	for {
		c := peek(p)
		p.i += 1
		which: int
		switch c {
		case 'i': which = 0
		case 'm': which = 1
		case 's': which = 2
		case '-':
			if removing { return fail(p, "Invalid group") }
			removing = true
			continue
		case ':':
			if !any { return fail(p, "Invalid group") }
			if on[0] || off[0] { p.ignore_case = on[0] }
			if on[1] || off[1] { p.multiline = on[1] }
			if on[2] || off[2] { p.dot_all = on[2] }
			return true
		case:
			return fail(p, "Invalid group")
		}
		if on[which] || off[which] { return fail(p, "Invalid group") }
		if removing { off[which] = true } else { on[which] = true }
		any = true
	}
}

@(private="file")
parse_group_name :: proc(p: ^Parser) -> (name: string, ok: bool) {
	text: [dynamic]u8
	for {
		if p.i >= len(p.src) { return "", fail(p, "Invalid capture group name") }
		c := next_char(p, true)
		if c == '>' { break }
		if c == '\\' {
			if !accept(p, 'u') { return "", fail(p, "Invalid Unicode escape") }
			valid: bool
			c, valid = parse_unicode_escape(p, true)
			if !valid { return "", fail(p, "Invalid Unicode escape") }
		}
		if !re_is_name_char(c, len(text) == 0) { return "", fail(p, "Invalid capture group name") }
		bytes, n := utf8.encode_rune(rune(c))
		append_list(&text, bytes[:n])
	}
	if len(text) == 0 { return "", fail(p, "Invalid capture group name") }
	return string(text[:]), true
}

re_is_name_char :: proc(c: u32, first: bool) -> bool {
	if c < 128 { return is_letter(c) || c == '$' || c == '_' || (!first && is_digit(c)) }
	if !first && (c == 0x200c || c == 0x200d) { return true }
	set, _ := re_binary_property(first ? "ID_Start" : "ID_Continue")
	return re_set_has(set[:], c)
}

@(private="file")
resolve_refs :: proc(p: ^Parser) -> bool {
	for ref in p.pending_refs {
		require_room(p) or_return
		refs: [dynamic]int
		known := false
		for g in p.groups {
			if g.hash != ref.hash || g.name != ref.node.name { continue }
			known = true
			if !exclusive(g.path, ref.path) { append_one(&refs, g.group) }
		}
		if !known { return fail(p, "Invalid named capture referenced") }
		ref.node.refs = refs[:]
	}
	return true
}

@(private="file")
char_node :: proc(p: ^Parser, c: u32) -> ^Re_Node {
	if p.ignore_case && (is_letter(c) || c >= 128) {
		set := re_set_of({c, c})
		re_set_close_case(&set, p.unicode)
		return set_node(set)
	}
	node := new_node(.Char)
	node.char = c
	return node
}

@(private="file")
set_node :: proc(set: Re_Set) -> ^Re_Node {
	if c, single := re_set_single(set[:]); single {
		node := new_node(.Char)
		node.char = c
		return node
	}
	node := new_node(.Set)
	node.set = set[:]
	return node
}

@(private="file")
closed_set_node :: proc(p: ^Parser, set: Re_Set) -> ^Re_Node {
	set := set
	if p.ignore_case { re_set_close_case(&set, p.unicode) }
	return set_node(set)
}

@(private="file")
parse_hex :: proc(p: ^Parser, digits: int) -> (c: u32, ok: bool) {
	start := p.i
	for _ in 0 ..< digits {
		d := hex_value(peek(p))
		if d < 0 {
			p.i = start
			return 0, false
		}
		c = c << 4 | u32(d)
		p.i += 1
	}
	return c, true
}

@(private="file")
hex_value :: proc "contextless" (c: u32) -> i32 {
	if is_digit(c) { return i32(c - '0') }
	if (c | 32) - 'a' < 6 { return i32((c | 32) - 'a' + 10) }
	return -1
}

@(private="file")
parse_unicode_escape :: proc(p: ^Parser, unicode: bool) -> (c: u32, ok: bool) {
	if unicode && accept(p, '{') {
		digits := 0
		for hex_value(peek(p)) >= 0 {
			c = c << 4 | u32(hex_value(peek(p)))
			if c > RE_MAX_CP { return 0, false }
			p.i += 1
			digits += 1
		}
		return c, digits > 0 && accept(p, '}')
	}
	c = parse_hex(p, 4) or_return
	if unicode && c & 0xfc00 == 0xd800 && peek(p) == '\\' && peek(p, 1) == 'u' {
		start := p.i
		p.i += 2
		if low, valid := parse_hex(p, 4); valid && low & 0xfc00 == 0xdc00 { return 0x10000 + (c - 0xd800) << 10 + (low - 0xdc00), true }
		p.i = start
	}
	return c, true
}

@(private="file")
word_set :: proc(p: ^Parser) -> Re_Set {
	set := re_set_of({'0', '9'}, {'A', 'Z'}, {'_', '_'}, {'a', 'z'})
	if p.ignore_case && p.unicode {
		re_set_add(&set, 0x17f, 0x17f)
		re_set_add(&set, 0x212a, 0x212a)
	}
	return set
}

@(private="file")
complement :: proc(p: ^Parser, set: Re_Set) -> Re_Set {
	return p.sets && p.ignore_case ? re_set_invert_folded(re_set_fold(set)) : re_set_invert(set)
}

@(private="file")
parse_class_escape :: proc(p: ^Parser, strings: ^[dynamic][]u32) -> (set: Re_Set, has_strings, matched, ok: bool) {
	c := peek(p)
	switch c {
	case 'd', 'D': set = re_set_of({'0', '9'})
	case 's', 'S':
		set = re_set_of({9, 13}, {32, 32}, {0xa0, 0xa0}, {0x1680, 0x1680}, {0x2000, 0x200a}, {0x2028, 0x2029}, {0x202f, 0x202f}, {0x205f, 0x205f}, {0x3000, 0x3000}, {0xfeff, 0xfeff})
	case 'w', 'W': set = word_set(p)
	case 'p', 'P':
		if !p.unicode { return nil, false, false, true }
		p.i += 1
		set, has_strings = parse_property(p, c == 'P', strings) or_return
		return c == 'P' ? complement(p, set) : set, has_strings, true, true
	case:
		return nil, false, false, true
	}
	p.i += 1
	return c < 'a' ? complement(p, set) : set, false, true, true
}

@(private="file")
parse_property :: proc(p: ^Parser, negated: bool, strings: ^[dynamic][]u32) -> (set: Re_Set, has_strings, ok: bool) {
	if !accept(p, '{') { return nil, false, fail(p, "Invalid property name") }
	text: [dynamic]u8
	equals := -1
	for {
		c := peek(p)
		p.i += 1
		if c == '}' { break }
		if c == '=' && equals < 0 {
			equals = len(text)
			continue
		}
		if !is_letter(c) && !is_digit(c) && c != '_' { return nil, false, fail(p, "Invalid property name") }
		append_one(&text, u8(c))
	}
	for &known in p.properties { if known.equals == equals && known.text == string(text[:]) { return re_set_of(..known.set[:]), false, true } }
	name, value := string(text[:]), ""
	if equals >= 0 { name, value = string(text[:equals]), string(text[equals:]) }
	found: bool
	set, found = re_property(name, value, equals >= 0)
	if found {
		append_one(&p.properties, Known_Property{string(text[:]), equals, re_set_of(..set[:])})
		return set, false, true
	}
	if p.sets && !negated && equals < 0 {
		set = {}
		if re_string_property(name, &set, strings) { return set, true, true }
	}
	return nil, false, fail(p, "Invalid property name")
}

@(private="file")
parse_char_escape :: proc(p: ^Parser, in_class: bool) -> (c: u32, ok: bool) {
	if p.i >= len(p.src) { return 0, fail(p, "\\ at end of pattern") }
	c = peek(p)
	switch c {
	case 'f': p.i += 1; return 12, true
	case 'n': p.i += 1; return 10, true
	case 'r': p.i += 1; return 13, true
	case 't': p.i += 1; return 9, true
	case 'v': p.i += 1; return 11, true
	case 'c':
		l := peek(p, 1)
		if is_letter(l) || (in_class && !p.unicode && (is_digit(l) || l == '_')) {
			p.i += 2
			return l & 31, true
		}
		if p.unicode { return 0, fail(p, "Invalid unicode escape") }
		return '\\', true
	case 'x':
		p.i += 1
		if h, valid := parse_hex(p, 2); valid { return h, true }
		if p.unicode { return 0, fail(p, "Invalid escape") }
		return 'x', true
	case 'u':
		p.i += 1
		start := p.i
		if h, valid := parse_unicode_escape(p, p.unicode); valid { return h, true }
		if p.unicode { return 0, fail(p, "Invalid Unicode escape") }
		p.i = start
		return 'u', true
	case '0' ..= '9':
		if c == '0' && !is_digit(peek(p, 1)) {
			p.i += 1
			return 0, true
		}
		if p.unicode { return 0, fail(p, in_class ? "Invalid class escape" : "Invalid decimal escape") }
		if c >= '8' {
			p.i += 1
			return c, true
		}
		value := u32(0)
		for n := 0; n < 3 && peek(p) - '0' < 8 && value * 8 + peek(p) - '0' < 256; n += 1 {
			value = value * 8 + peek(p) - '0'
			p.i += 1
		}
		return value, true
	}
	if p.unicode {
		if !is_syntax_char(c) && c != '/' && !(in_class && c == '-') { return 0, fail(p, "Invalid escape") }
		p.i += 1
		return c, true
	}
	if c == 'k' && p.named { return 0, fail(p, "Invalid named reference") }
	return next_char(p, false), true
}

@(private="file")
parse_atom_escape :: proc(p: ^Parser) -> (node: ^Re_Node, ok: bool) {
	c := peek(p)
	switch c {
	case 'b', 'B':
		p.i += 1
		node = new_node(c == 'b' ? .Word_Boundary : .Not_Word_Boundary)
		node.ignore_case = p.ignore_case && p.unicode
		return node, true
	case 'k':
		if !p.named { break }
		p.i += 1
		if !accept(p, '<') { return nil, fail(p, "Invalid named reference") }
		node = backref_node(p)
		node.name = parse_group_name(p) or_return
		append_one(&p.pending_refs, Pending_Ref{node, name_hash(node.name), clone_list(p.path[:])})
		return node, true
	case '1' ..= '9':
		start := p.i
		n, _ := parse_count(p)
		if int(n) < p.total_groups {
			node = backref_node(p)
			node.refs = clone_list([]int{int(n)})
			return node, true
		}
		if p.unicode { return nil, fail(p, "Invalid escape") }
		p.i = start
	}
	strings: [dynamic][]u32
	set, _, matched := parse_class_escape(p, &strings) or_return
	if matched {
		if len(strings) > 0 { return strings_node(p, set, strings[:]), true }
		return closed_set_node(p, set), true
	}
	return char_node(p, parse_char_escape(p, false) or_return), true
}

@(private="file")
backref_node :: proc(p: ^Parser) -> ^Re_Node {
	node := new_node(.Backref)
	node.ignore_case = p.ignore_case
	p.has_backrefs = true
	return node
}

@(private="file")
parse_class :: proc(p: ^Parser) -> (node: ^Re_Node, ok: bool) {
	if p.sets {
		class := parse_class_set(p) or_return
		return strings_node(p, class.set, class.strings[:]), true
	}
	negated := accept(p, '^')
	set: Re_Set
	unused: [dynamic][]u32
	for {
		if p.i >= len(p.src) { return nil, fail(p, "Unterminated character class") }
		require_room(p) or_return
		if accept(p, ']') { break }
		from, from_set, from_is_set := parse_class_atom(p, &unused) or_return
		if from_is_set { append_list(&set, from_set[:]) }
		if peek(p) == '-' && peek(p, 1) != ']' && p.i + 1 < len(p.src) {
			p.i += 1
			to, to_set, to_is_set := parse_class_atom(p, &unused) or_return
			if from_is_set || to_is_set {
				if p.unicode { return nil, fail(p, "Invalid character class") }
				re_set_add(&set, '-', '-')
				if !from_is_set { re_set_add(&set, from, from) }
				if to_is_set { append_list(&set, to_set[:]) } else { re_set_add(&set, to, to) }
				continue
			}
			if from > to { return nil, fail(p, "Range out of order in character class") }
			re_set_add(&set, from, to)
		} else if !from_is_set {
			re_set_add(&set, from, from)
		}
	}
	re_set_normalize(&set)
	if p.ignore_case { re_set_close_case(&set, p.unicode) }
	return set_node(negated ? re_set_invert(set) : set), true
}

@(private="file")
parse_class_atom :: proc(p: ^Parser, strings: ^[dynamic][]u32) -> (c: u32, set: Re_Set, is_set, ok: bool) {
	if p.i >= len(p.src) { return 0, nil, false, fail(p, "Unterminated character class") }
	if !accept(p, '\\') { return next_char(p, p.unicode), nil, false, true }
	if accept(p, 'b') { return 8, nil, false, true }
	set, _, is_set = parse_class_escape(p, strings) or_return
	if is_set { return 0, set, true, true }
	return parse_char_escape(p, true) or_return, nil, false, true
}

@(private="file")
Class :: struct { set: Re_Set, strings: [dynamic][]u32, may_contain_strings: bool }

@(private="file")
Class_Op :: enum u8 { Union, Intersection, Subtraction }

@(private="file")
parse_class_set :: proc(p: ^Parser) -> (class: Class, ok: bool) {
	if !go_deeper(p) { return }
	defer p.depth -= 1
	negated := accept(p, '^')
	op := Class_Op.Union
	for count := 0;; count += 1 {
		if p.i >= len(p.src) { return {}, fail(p, "Unterminated character class") }
		require_room(p) or_return
		if accept(p, ']') { break }
		double := peek(p) == peek(p, 1) ? peek(p) : 0
		if double == '&' || double == '-' {
			next: Class_Op = double == '&' ? .Intersection : .Subtraction
			if count == 0 || (count > 1 && op != next) { return {}, fail(p, "Invalid set operation in character class") }
			op = next
			p.i += 2
			if peek(p) == '&' && op == .Intersection { return {}, fail(p, "Invalid character in character class") }
		} else if op != .Union {
			return {}, fail(p, "Invalid set operation in character class")
		}
		operand, char, is_char := parse_class_operand(p) or_return
		if op == .Union {
			if is_char && peek(p) == '-' && peek(p, 1) != '-' {
				p.i += 1
				_, to, to_is_char := parse_class_operand(p) or_return
				if !to_is_char { return {}, fail(p, "Invalid character class") }
				if char > to { return {}, fail(p, "Range out of order in character class") }
				operand.set = re_set_of({char, to})
				if p.ignore_case { operand.set = re_set_fold(operand.set) }
				count += 1
			}
			append_list(&class.set, operand.set[:])
			add_strings(&class.strings, operand.strings[:])
			class.may_contain_strings |= operand.may_contain_strings
			continue
		}
		re_set_normalize(&class.set)
		kept: [dynamic][]u32
		for s in class.strings { if contains_string(operand.strings[:], s) == (op == .Intersection) { append_one(&kept, s) } }
		class.strings = kept
		if op == .Intersection {
			class.set = re_set_intersect(class.set[:], operand.set[:])
			class.may_contain_strings &= operand.may_contain_strings
		} else {
			class.set = re_set_subtract(class.set, operand.set)
		}
	}
	re_set_normalize(&class.set)
	if negated {
		if class.may_contain_strings { return {}, fail(p, "Negated character class may contain strings") }
		class.set = p.ignore_case ? re_set_invert_folded(class.set) : re_set_invert(class.set)
	}
	return class, true
}

@(private="file")
contains_string :: proc(list: [][]u32, s: []u32) -> bool {
	for t in list { if slice.equal(s, t) { return true } }
	return false
}

@(private="file")
add_strings :: proc(list: ^[dynamic][]u32, more: [][]u32) {
	if len(list) == 0 { append_list(list, more); return }
	n := len(list)
	for s in more { if !contains_string(list[:n], s) { append_one(list, s) } }
}

@(private="file")
is_reserved_punctuator :: proc "contextless" (c: u32) -> bool {
	switch c {
	case '&', '-', '!', '#', '%', ',', ':', ';', '<', '=', '>', '@', '`', '~': return true
	}
	return false
}

@(private="file")
parse_class_set_char :: proc(p: ^Parser) -> (c: u32, ok: bool) {
	if p.i >= len(p.src) { return 0, fail(p, "Unterminated character class") }
	c = peek(p)
	if c == '\\' {
		p.i += 1
		if accept(p, 'b') { return 8, true }
		if is_reserved_punctuator(peek(p)) { return next_char(p, true), true }
		return parse_char_escape(p, false)
	}
	switch c {
	case '(', ')', '[', ']', '{', '}', '/', '-', '|': return 0, fail(p, "Invalid character in character class")
	case '&', '!', '#', '$', '%', '*', '+', ',', '.', ':', ';', '<', '=', '>', '?', '@', '^', '`', '~':
		if peek(p, 1) == c { return 0, fail(p, "Invalid set operation in character class") }
	}
	return next_char(p, true), true
}

@(private="file")
parse_class_operand :: proc(p: ^Parser) -> (class: Class, char: u32, is_char, ok: bool) {
	if accept(p, '[') {
		class = parse_class_set(p) or_return
		return class, 0, false, true
	}
	if peek(p) == '\\' {
		if peek(p, 1) == 'q' && peek(p, 2) == '{' {
			p.i += 3
			class = parse_string_disjunction(p) or_return
			return class, 0, false, true
		}
		p.i += 1
		matched: bool
		class.set, class.may_contain_strings, matched = parse_class_escape(p, &class.strings) or_return
		if matched {
			if p.ignore_case {
				class.set = re_set_fold(class.set)
				for s in class.strings { for &c in s { c = re_canonicalize(c, true) } }
			}
			return class, 0, false, true
		}
		p.i -= 1
	}
	char = parse_class_set_char(p) or_return
	folded := p.ignore_case ? re_canonicalize(char, true) : char
	class.set = re_set_of({folded, folded})
	return class, char, true, true
}

@(private="file")
parse_string_disjunction :: proc(p: ^Parser) -> (class: Class, ok: bool) {
	text: [dynamic]u32
	for {
		if p.i >= len(p.src) { return {}, fail(p, "Invalid escape") }
		require_room(p) or_return
		if peek(p) == '|' || peek(p) == '}' {
			if len(text) == 1 {
				re_set_add(&class.set, text[0], text[0])
			} else {
				class.may_contain_strings = true
				add_strings(&class.strings, [][]u32{clone_list(text[:])})
			}
			clear(&text)
			p.i += 1
			if p.src[p.i - 1] == '}' { break }
			continue
		}
		c := parse_class_set_char(p) or_return
		append_one(&text, p.ignore_case ? re_canonicalize(c, true) : c)
	}
	re_set_normalize(&class.set)
	return class, true
}

@(private="file")
strings_node :: proc(p: ^Parser, set: Re_Set, strings: [][]u32) -> ^Re_Node {
	if len(strings) == 0 { return closed_set_node(p, set) }
	kids: [dynamic]^Re_Node
	longest := 0
	has_empty := false
	for s in strings {
		longest = max(longest, len(s))
		has_empty |= len(s) == 0
	}
	for length := longest; length > 0; {
		shorter := 0
		for s in strings {
			if len(s) < length { shorter = max(shorter, len(s)) }
			if len(s) != length { continue }
			seq := new_node(.Seq)
			seq.kids = make_list(^Re_Node, len(s))
			for c, i in s { seq.kids[i] = char_node(p, c) }
			append_one(&kids, seq)
		}
		length = shorter
	}
	if len(set) > 0 { append_one(&kids, closed_set_node(p, set)) }
	if has_empty { append_one(&kids, new_node(.Empty)) }
	if len(kids) == 1 { return kids[0] }
	node := new_node(.Alt)
	node.kids = kids[:]
	return node
}
