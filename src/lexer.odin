package day

import "core:strings"
import "core:unicode/utf8"

Tok :: enum u8 {
	Invalid, EOF, Num, BigInt, Str, Template, Private_Name,
	LBrace, RBrace, LParen, RParen, LBracket, RBracket, Semi, Comma, Colon, Dot, Ellipsis, Arrow, Question, Quest_Dot,
	Tilde, Bang, Inc, Dec,
	Assign, Add_Assign, Sub_Assign, Mul_Assign, Div_Assign, Mod_Assign, Exp_Assign,
	And_Assign, Or_Assign, Xor_Assign, Shl_Assign, Shr_Assign, UShr_Assign,
	LAnd_Assign, LOr_Assign, Nullish_Assign,
	LAnd, LOr, Nullish,
	Add, Sub, Mul, Div, Mod, Exp, BitAnd, BitOr, BitXor, Shl, Shr, UShr, Lt, Le, Gt, Ge, Eq, Ne, SEq, SNe,
	InstanceOf, In,
	Break, Case, Catch, Class, Const, Continue, Debugger, Default, Delete, Do, Else, Enum, Export, Extends, False, Finally,
	For, Function, If, Import, New, Null, Return, Super, Switch, This, Throw, True, Try, Typeof, Var, Void, While, With,
	Escaped_Keyword,
	Ident, As, Async, Await, From, Get, Of, Set, Using, Meta, Target, Eval, Arguments,
	Let, Static, Yield, Implements, Interface, Package, Private, Protected, Public,
}
FIRST_NAME          :: Tok.InstanceOf
FIRST_IDENT         :: Tok.Ident
FIRST_STRICT_WORD   :: Tok.Let

Token :: struct {
	kind: Tok,
	nl, escaped, octal, tail, bad_escape: bool,
	pos, end: Pos,
	num: f64,
	str, raw: string,
}

Char_Class :: enum u8 { Id_Start, Id_Part, Digit, Hex, Str_Stop }
@(private, rodata) char_class := #partial [256]bit_set[Char_Class; u8]{
	'a'..='f' = {.Id_Start, .Id_Part, .Hex}, 'g'..='z' = {.Id_Start, .Id_Part},
	'A'..='F' = {.Id_Start, .Id_Part, .Hex}, 'G'..='Z' = {.Id_Start, .Id_Part},
	'$' = {.Id_Start, .Id_Part}, '_' = {.Id_Start, .Id_Part},
	'0'..='9' = {.Id_Part, .Digit, .Hex},
	'"' = {.Str_Stop}, '\'' = {.Str_Stop}, '\\' = {.Str_Stop}, '\n' = {.Str_Stop}, '\r' = {.Str_Stop},
}

@(private, rodata) keyword_slots := #partial [256]Tok{
	5 = .In, 6 = .Package, 7 = .From, 9 = .Eval, 12 = .Null, 16 = .Try, 17 = .Delete, 25 = .Var, 27 = .Do, 36 = .Debugger, 40 = .Yield,
	45 = .If, 50 = .Function, 51 = .Of, 53 = .While, 54 = .Catch, 55 = .Async, 58 = .Else, 68 = .Target, 72 = .Void, 76 = .Get,
	77 = .Default, 78 = .Continue, 79 = .Interface, 80 = .Static, 81 = .Let, 83 = .Public, 87 = .This, 88 = .Set, 89 = .Protected,
	93 = .For, 95 = .Class, 101 = .InstanceOf, 108 = .Private, 109 = .True, 112 = .Implements, 121 = .With, 129 = .Import, 132 = .As,
	133 = .Arguments, 134 = .Const, 144 = .Super, 146 = .New, 159 = .Using, 171 = .Extends, 172 = .Throw, 174 = .Typeof, 180 = .Await,
	191 = .Export, 196 = .Meta, 203 = .Switch, 208 = .Finally, 218 = .Break, 220 = .Return, 238 = .Enum, 246 = .Case, 250 = .False,
}
@(private, rodata) keyword_names := #partial [Tok]string{
	.InstanceOf = "instanceof", .In = "in", .Break = "break", .Case = "case", .Catch = "catch", .Class = "class", .Const = "const",
	.Continue = "continue", .Debugger = "debugger", .Default = "default", .Delete = "delete", .Do = "do", .Else = "else",
	.Enum = "enum", .Export = "export", .Extends = "extends", .False = "false", .Finally = "finally", .For = "for",
	.Function = "function", .If = "if", .Import = "import", .New = "new", .Null = "null", .Return = "return", .Super = "super",
	.Switch = "switch", .This = "this", .Throw = "throw", .True = "true", .Try = "try", .Typeof = "typeof", .Var = "var",
	.Void = "void", .While = "while", .With = "with", .As = "as", .Async = "async", .Await = "await", .From = "from", .Get = "get",
	.Of = "of", .Set = "set", .Using = "using", .Meta = "meta", .Target = "target", .Eval = "eval", .Arguments = "arguments",
	.Let = "let", .Static = "static", .Yield = "yield", .Implements = "implements", .Interface = "interface",
	.Package = "package", .Private = "private", .Protected = "protected", .Public = "public",
}

@(private) keyword_of :: #force_inline proc "contextless" (s: string) -> Tok {
	if len(s) < 2 || len(s) > 10 || s[0] < 'a' { return .Ident }
	k := keyword_slots[s[0] + s[1] * 6 + s[len(s) - 1] * 21 + u8(len(s))]
	return k != .Invalid && keyword_names[k] == s ? k : .Ident
}

@(private) lex_fail :: proc(p: ^Parser, pos: int, msg: string) {
	p_fail(p, Pos(pos), msg)
	p.tok.kind = .Invalid
}

@(private) unicode_space :: proc "contextless" (r: rune) -> (space, newline: bool) {
	switch r {
	case 0x2028, 0x2029: return true, true
	case 0xa0, 0xfeff, 0x1680, 0x2000..=0x200a, 0x202f, 0x205f, 0x3000: return true, false
	}
	return
}

@(private) at_line_break :: #force_inline proc "contextless" (text: string, i: int) -> bool {
	c := text[i]
	return c == '\n' || c == '\r' || (c == 0xe2 && i + 2 < len(text) && text[i + 1] == 0x80 && text[i + 2] | 1 == 0xa9)
}

@(private) skip_line :: proc "contextless" (text: string, from: int) -> int {
	i := from
	for i < len(text) && !at_line_break(text, i) { i += 1 }
	return i
}

lex_next :: proc(p: ^Parser) {
	text := p.text
	n := len(text)
	i := p.pos
	line_start := p.tok.kind == .Invalid
	p.prev_end = p.tok.end
	nl := false
	skip: for i < n {
		switch text[i] {
		case ' ', '\t', 0x0b, 0x0c:
			i += 1
			for i < n && text[i] == ' ' { i += 1 }
		case '\n', '\r':
			nl = true
			i += 1
		case '/':
			if i + 1 >= n { break skip }
			if text[i + 1] == '/' {
				i = skip_line(text, i + 2)
			} else if text[i + 1] == '*' {
				start := i
				i += 2
				for {
					if i + 1 >= n { p.tok.pos = Pos(start); lex_fail(p, start, "Unterminated comment"); p.pos = n; return }
					if text[i] == '*' && text[i + 1] == '/' { break }
					if at_line_break(text, i) { nl = true }
					i += 1
				}
				i += 2
			} else { break skip }
		case '<':
			if p.module || !strings.has_prefix(text[i:], "<!--") { break skip }
			i = skip_line(text, i + 4)
		case '-':
			if p.module || !(nl || line_start) || !strings.has_prefix(text[i:], "-->") { break skip }
			i = skip_line(text, i + 3)
		case 0x80 ..= 0xff:
			r, w := utf8.decode_rune(text[i:])
			space, newline := unicode_space(r)
			if !space { break skip }
			nl |= newline
			i += w
		case: break skip
		}
	}
	t := &p.tok
	t.nl = nl
	t.escaped = false
	t.pos = Pos(i)
	if i >= n { t.kind = .EOF; t.end = Pos(n); p.pos = n; return }

	c := text[i]
	if .Id_Start in char_class[c] {
		j := i + 1
		for j < n && (.Id_Part in char_class[text[j]]) { j += 1 }
		if j < n && (text[j] >= 0x80 || text[j] == '\\') { lex_name_slow(p, i, false); return }
		t.str = text[i:j]
		t.kind = keyword_of(t.str)
		t.end = Pos(j)
		p.pos = j
		return
	}
	at :: #force_inline proc "contextless" (text: string, i: int) -> u8 { return i < len(text) ? text[i] : 0 }
	k: Tok
	w := 1
	c1 := at(text, i + 1)
	switch c {
	case '0' ..= '9': lex_number(p, i); return
	case '"', '\'': lex_string(p, i); return
	case '`': lex_template(p, i); return
	case '(': k = .LParen
	case ')': k = .RParen
	case '{': k = .LBrace
	case '}': k = .RBrace
	case '[': k = .LBracket
	case ']': k = .RBracket
	case ';': k = .Semi
	case ',': k = .Comma
	case ':': k = .Colon
	case '~': k = .Tilde
	case '.':
		if c1 >= '0' && c1 <= '9' { lex_number(p, i); return }
		if c1 == '.' && at(text, i + 2) == '.' { k, w = .Ellipsis, 3 } else { k = .Dot }
	case '=':
		if c1 == '=' { if at(text, i + 2) == '=' { k, w = .SEq, 3 } else { k, w = .Eq, 2 } }
		else if c1 == '>' { k, w = .Arrow, 2 }
		else { k = .Assign }
	case '!':
		if c1 == '=' { if at(text, i + 2) == '=' { k, w = .SNe, 3 } else { k, w = .Ne, 2 } } else { k = .Bang }
	case '+':
		if c1 == '+' { k, w = .Inc, 2 } else if c1 == '=' { k, w = .Add_Assign, 2 } else { k = .Add }
	case '-':
		if c1 == '-' { k, w = .Dec, 2 } else if c1 == '=' { k, w = .Sub_Assign, 2 } else { k = .Sub }
	case '*':
		if c1 == '*' { if at(text, i + 2) == '=' { k, w = .Exp_Assign, 3 } else { k, w = .Exp, 2 } }
		else if c1 == '=' { k, w = .Mul_Assign, 2 }
		else { k = .Mul }
	case '/': if c1 == '=' { k, w = .Div_Assign, 2 } else { k = .Div }
	case '%': if c1 == '=' { k, w = .Mod_Assign, 2 } else { k = .Mod }
	case '^': if c1 == '=' { k, w = .Xor_Assign, 2 } else { k = .BitXor }
	case '&':
		if c1 == '&' { if at(text, i + 2) == '=' { k, w = .LAnd_Assign, 3 } else { k, w = .LAnd, 2 } }
		else if c1 == '=' { k, w = .And_Assign, 2 }
		else { k = .BitAnd }
	case '|':
		if c1 == '|' { if at(text, i + 2) == '=' { k, w = .LOr_Assign, 3 } else { k, w = .LOr, 2 } }
		else if c1 == '=' { k, w = .Or_Assign, 2 }
		else { k = .BitOr }
	case '?':
		if c1 == '?' { if at(text, i + 2) == '=' { k, w = .Nullish_Assign, 3 } else { k, w = .Nullish, 2 } }
		else if c1 == '.' && .Digit not_in char_class[at(text, i + 2)] { k, w = .Quest_Dot, 2 }
		else { k = .Question }
	case '<':
		if c1 == '<' { if at(text, i + 2) == '=' { k, w = .Shl_Assign, 3 } else { k, w = .Shl, 2 } }
		else if c1 == '=' { k, w = .Le, 2 }
		else { k = .Lt }
	case '>':
		if c1 == '=' { k, w = .Ge, 2 }
		else if c1 != '>' { k = .Gt }
		else {
			c2 := at(text, i + 2)
			if c2 == '=' { k, w = .Shr_Assign, 3 }
			else if c2 != '>' { k, w = .Shr, 2 }
			else if at(text, i + 3) == '=' { k, w = .UShr_Assign, 4 }
			else { k, w = .UShr, 3 }
		}
	case '#':
		if .Id_Start in char_class[c1] || c1 == '\\' || c1 >= 0x80 {
			lex_name_slow(p, i + 1, true)
			t.pos = Pos(i)
			return
		}
		lex_fail(p, i, "Invalid or unexpected token")
		return
	case '\\', 0x80 ..= 0xff: lex_name_slow(p, i, false); return
	case:
		lex_fail(p, i, "Invalid or unexpected token")
		return
	}
	t.kind = k
	t.end = Pos(i + w)
	p.pos = i + w
}

@(private) lex_name_slow :: proc(p: ^Parser, start: int, private: bool) {
	text := p.text
	i := start
	clear(&p.buf)
	escaped := false
	for i < len(text) {
		c := text[i]
		first := i == start
		if c < 0x80 && c != '\\' {
			if (first ? Char_Class.Id_Start : .Id_Part) not_in char_class[c] { break }
			append_one(&p.buf, c)
			i += 1
			continue
		}
		r: rune
		next := i
		if c == '\\' {
			ok: bool
			r, next, ok = lex_unicode_escape(text, i + 1)
			if !ok || !(first ? p_is_id(p, r, true) : p_is_id(p, r, false)) { lex_fail(p, i, "Invalid Unicode escape sequence"); return }
			escaped = true
		} else {
			w: int
			r, w = utf8.decode_rune(text[i:])
			next = i + w
			if !(first ? p_is_id(p, r, true) : p_is_id(p, r, false)) {
				if first { lex_fail(p, i, "Invalid or unexpected token"); return }
				break
			}
		}
		push_rune(&p.buf, r)
		i = next
	}
	t := &p.tok
	t.str = escaped ? strings.clone(string(p.buf[:])) : text[start:i]
	t.escaped = escaped
	t.end = Pos(i)
	p.pos = i
	if private { t.kind = .Private_Name; return }
	t.kind = keyword_of(t.str)
	if escaped && t.kind < FIRST_IDENT { t.kind = .Escaped_Keyword }
}

@(private) p_is_id :: proc(p: ^Parser, r: rune, first: bool) -> bool {
	if r < 128 { return (first ? Char_Class.Id_Start : .Id_Part) in char_class[u8(r)] }
	if !first && (r == 0x200c || r == 0x200d) { return true }
	set := &p.id_sets[int(first)]
	if len(set) == 0 { set^, _ = re_binary_property(first ? "ID_Start" : "ID_Continue") }
	return re_set_has(set[:], u32(r))
}

@(private) hex_value :: #force_inline proc "contextless" (c: u8) -> u32 { return u32(c & 15) + (c > '9' ? 9 : 0) }

@(private) lex_unicode_escape :: proc "contextless" (text: string, from: int) -> (r: rune, next: int, ok: bool) {
	i := from
	if i >= len(text) || text[i] != 'u' { return }
	i += 1
	v := u32(0)
	if i < len(text) && text[i] == '{' {
		i += 1
		start := i
		for i < len(text) && (.Hex in char_class[text[i]]) {
			v = v << 4 | hex_value(text[i])
			if v > 0x10ffff { return }
			i += 1
		}
		if i == start || i >= len(text) || text[i] != '}' { return }
		return rune(v), i + 1, true
	}
	if i + 4 > len(text) { return }
	for _ in 0 ..< 4 {
		if .Hex not_in char_class[text[i]] { return }
		v = v << 4 | hex_value(text[i])
		i += 1
	}
	return rune(v), i, true
}

@(private) push_rune :: proc(buf: ^[dynamic]u8, r: rune) {
	c := u32(r)
	n := len(buf)
	if c < 0x80 { append_one(buf, u8(c)); return }
	if c < 0x800 { append(buf, u8(0xc0 | c >> 6), u8(0x80 | c & 63)); return }
	if c >= 0xdc00 && c < 0xe000 && n >= 3 && buf[n - 3] == 0xed && buf[n - 2] >= 0xa0 && buf[n - 2] < 0xb0 {
		hi := u32(0xd000) | u32(buf[n - 2] & 63) << 6 | u32(buf[n - 1] & 63)
		resize(buf, n - 3)
		c = 0x10000 + (hi - 0xd800) << 10 + (c - 0xdc00)
	}
	if c < 0x10000 { append(buf, u8(0xe0 | c >> 12), u8(0x80 | c >> 6 & 63), u8(0x80 | c & 63)); return }
	append(buf, u8(0xf0 | c >> 18), u8(0x80 | c >> 12 & 63), u8(0x80 | c >> 6 & 63), u8(0x80 | c & 63))
}

@(private) lex_escape :: proc(p: ^Parser, from: int, template: bool) -> (next: int, ok: bool) {
	text := p.text
	i := from
	if i >= len(text) { return i, false }
	c := text[i]
	i += 1
	switch c {
	case 'n': append_one(&p.buf, '\n')
	case 't': append_one(&p.buf, '\t')
	case 'r': append_one(&p.buf, '\r')
	case 'b': append_one(&p.buf, 8)
	case 'f': append_one(&p.buf, 12)
	case 'v': append_one(&p.buf, 11)
	case '\r': if i < len(text) && text[i] == '\n' { i += 1 }
	case '\n':
	case 'x':
		if i + 2 > len(text) || .Hex not_in char_class[text[i]] || .Hex not_in char_class[text[i + 1]] { return i, false }
		push_rune(&p.buf, rune(hex_value(text[i]) << 4 | hex_value(text[i + 1])))
		i += 2
	case 'u':
		r, end, good := lex_unicode_escape(text, i - 1)
		if !good { return i, false }
		push_rune(&p.buf, r)
		i = end
	case '0' ..= '9':
		followed := i < len(text) && .Digit in char_class[text[i]]
		if c == '0' && !followed { append_one(&p.buf, 0); break }
		if template { return i, false }
		p.tok.octal = true
		if c >= '8' { append_one(&p.buf, c); break }
		v := u32(c - '0')
		for limit := c <= '3' ? 2 : 1; limit > 0 && i < len(text) && text[i] >= '0' && text[i] <= '7'; limit -= 1 {
			v = v * 8 + u32(text[i] - '0')
			i += 1
		}
		push_rune(&p.buf, rune(v))
	case:
		if at_line_break(text, i - 1) { return i + 2, true }
		append_one(&p.buf, c)
	}
	return i, true
}

@(private) lex_string :: proc(p: ^Parser, start: int) {
	text := p.text
	quote := text[start]
	i := start + 1
	chunk := i
	t := &p.tok
	t.octal = false
	for {
		for i < len(text) && (.Str_Stop not_in char_class[text[i]]) { i += 1 }
		if i >= len(text) || text[i] == '\n' || text[i] == '\r' { lex_fail(p, start, "Invalid or unexpected token"); return }
		c := text[i]
		if c == quote { break }
		if c != '\\' { i += 1; continue }
		if !t.escaped { clear(&p.buf); t.escaped = true }
		append(&p.buf, text[chunk:i])
		next, ok := lex_escape(p, i + 1, false)
		if !ok { lex_fail(p, i, "Invalid escape sequence"); return }
		i = next
		chunk = i
	}
	if t.escaped {
		append(&p.buf, text[chunk:i])
		t.str = strings.clone(string(p.buf[:]))
	} else { t.str = text[chunk:i] }
	t.kind = .Str
	t.end = Pos(i + 1)
	p.pos = i + 1
}

lex_template :: proc(p: ^Parser, start: int) {
	text := p.text
	i := start + 1
	chunk, first := i, i
	t := &p.tok
	t.bad_escape = false
	t.octal = false
	dirty, returns := false, false
	for {
		if i >= len(text) { lex_fail(p, start, "Unterminated template literal"); return }
		c := text[i]
		if c == '`' || (c == '$' && i + 1 < len(text) && text[i + 1] == '{') { break }
		if c != '\\' && c != '\r' { i += 1; continue }
		if !dirty { clear(&p.buf); dirty = true }
		append(&p.buf, text[chunk:i])
		if c == '\r' {
			returns = true
			append_one(&p.buf, '\n')
			i += i + 1 < len(text) && text[i + 1] == '\n' ? 2 : 1
		} else {
			if i + 1 < len(text) && text[i + 1] == '\r' { returns = true }
			next, ok := lex_escape(p, i + 1, true)
			if !ok { t.bad_escape = true }
			i = next
		}
		chunk = i
	}
	t.raw = text[first:i]
	if returns {
		t.raw, _ = strings.replace_all(t.raw, "\r\n", "\n")
		t.raw, _ = strings.replace_all(t.raw, "\r", "\n")
	}
	if dirty {
		append(&p.buf, text[chunk:i])
		t.str = strings.clone(string(p.buf[:]))
	} else { t.str = t.raw }
	t.kind = .Template
	t.tail = text[i] == '`'
	i += t.tail ? 1 : 2
	t.end = Pos(i)
	p.pos = i
}

lex_regex :: proc(p: ^Parser) -> (pattern, flags: string, ok: bool) {
	text := p.text
	start := int(p.tok.pos)
	i := start + 1
	in_class := false
	for {
		if i >= len(text) || at_line_break(text, i) { lex_fail(p, start, "Invalid regular expression: missing /"); return }
		c := text[i]
		if c == '\\' {
			i += 1
			if i >= len(text) || at_line_break(text, i) { lex_fail(p, start, "Invalid regular expression: missing /"); return }
		} else if c == '[' { in_class = true } else if c == ']' { in_class = false } else if c == '/' && !in_class { break }
		i += 1
	}
	pattern = text[start + 1:i]
	i += 1
	flags_start := i
	seen: u32
	for i < len(text) && (.Id_Part in char_class[text[i]]) {
		index := strings.index_byte("dgimsuvy", text[i])
		if index < 0 || seen & (1 << uint(index)) != 0 { lex_fail(p, i, "Invalid regular expression flags"); return }
		seen |= 1 << uint(index)
		i += 1
	}
	UNICODE :: 1 << 5 | 1 << 6
	if seen & UNICODE == UNICODE || (i < len(text) && text[i] == '\\') { lex_fail(p, flags_start, "Invalid regular expression flags"); return }
	if i < len(text) && text[i] >= 0x80 {
		r, _ := utf8.decode_rune(text[i:])
		if p_is_id(p, r, false) { lex_fail(p, i, "Invalid regular expression flags"); return }
	}
	if !p.checked {
		if message, valid := re_validate(pattern, text[flags_start:i]); !valid {
			lex_fail(p, start, strings.concatenate({"Invalid regular expression: /", pattern, "/: ", message}))
			return
		}
	}
	p.tok.end = Pos(i)
	p.pos = i
	return pattern, text[flags_start:i], true
}

@(private) lex_digits :: proc(p: ^Parser, from: int, class: Char_Class, separators: bool) -> (end: int, separated, ok: bool) {
	text := p.text
	i := from
	for i < len(text) {
		if class in char_class[text[i]] { i += 1; continue }
		if text[i] != '_' { break }
		if !separators || i == from || text[i - 1] == '_' || i + 1 >= len(text) || class not_in char_class[text[i + 1]] {
			lex_fail(p, i, "Numeric separators are not allowed here")
			return i, false, false
		}
		separated = true
		i += 1
	}
	return i, separated, true
}

@(private) strip_separators :: proc(s: string) -> string {
	out, _ := strings.remove_all(s, "_")
	return out
}

@(private) lex_number :: proc(p: ^Parser, start: int) {
	text := p.text
	t := &p.tok
	t.kind = .Num
	t.octal = false
	i := start
	separated, ok: bool
	big_allowed := true
	if text[i] == '0' && i + 1 < len(text) {
		shift := uint(0)
		switch text[i + 1] | 0x20 {
		case 'x': shift = 4
		case 'o': shift = 3
		case 'b': shift = 1
		}
		if shift != 0 {
			i, separated, ok = lex_digits(p, start + 2, .Hex, true)
			if !ok { return }
			if i == start + 2 { lex_fail(p, start, "Invalid or unexpected token"); return }
			digits := text[start + 2:i]
			for c in transmute([]u8)digits {
				if c != '_' && hex_value(c) >> shift != 0 { lex_fail(p, start, "Invalid or unexpected token"); return }
			}
			t.num = parse_power_of_two_radix(digits, shift)
			lex_number_end(p, start, i, separated, true)
			return
		}
		if .Digit in char_class[text[i + 1]] || text[i + 1] == '_' {
			t.octal = true
			big_allowed = false
			octal := true
			for i < len(text) && (.Digit in char_class[text[i]]) { octal &= text[i] < '8'; i += 1 }
			if i < len(text) && text[i] == '_' { lex_fail(p, i, "Numeric separators are not allowed here"); return }
			if octal {
				t.num = parse_power_of_two_radix(text[start:i], 3)
				lex_number_end(p, start, i, false, false)
				return
			}
			i = start
		}
	}
	mantissa, digits, scale := u64(0), 0, 0
	i, separated, ok = lex_digits(p, start, .Digit, true)
	if !ok { return }
	for c in transmute([]u8)text[start:i] {
		if c != '_' { mantissa = mantissa * 10 + u64(c - '0'); digits += 1 }
	}
	if i < len(text) && text[i] == '.' {
		big_allowed = false
		from := i + 1
		more: bool
		i, more, ok = lex_digits(p, from, .Digit, true)
		if !ok { return }
		separated |= more
		for c in transmute([]u8)text[from:i] {
			if c != '_' { mantissa = mantissa * 10 + u64(c - '0'); digits += 1; scale -= 1 }
		}
	}
	if i < len(text) && text[i] | 0x20 == 'e' {
		big_allowed = false
		from := i + 1
		negative := false
		if from < len(text) && (text[from] == '+' || text[from] == '-') { negative = text[from] == '-'; from += 1 }
		more: bool
		i, more, ok = lex_digits(p, from, .Digit, true)
		if !ok { return }
		if i == from { lex_fail(p, start, "Invalid or unexpected token"); return }
		separated |= more
		exponent := 0
		for c in transmute([]u8)text[from:i] {
			if c != '_' { exponent = min(exponent * 10 + int(c - '0'), 1 << 20) }
		}
		scale += negative ? -exponent : exponent
	}
	@(static, rodata) powers := [23]f64{
		1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22,
	}
	if digits <= 19 && mantissa <= 1 << 53 && scale >= -22 && scale <= 22 {
		t.num = scale < 0 ? f64(mantissa) / powers[-scale] : f64(mantissa) * powers[scale]
	} else if !(big_allowed && i < len(text) && text[i] == 'n') {
		t.num, _ = parse_f64(separated ? strip_separators(text[start:i]) : text[start:i])
	}
	lex_number_end(p, start, i, separated, big_allowed)
}

@(private) lex_number_end :: proc(p: ^Parser, start, end: int, separated, big_allowed: bool) {
	text := p.text
	i := end
	if big_allowed && i < len(text) && text[i] == 'n' {
		p.tok.kind = .BigInt
		p.tok.str = separated ? strip_separators(text[start:end]) : text[start:end]
		i += 1
	}
	if i < len(text) {
		c := text[i]
		bad := .Id_Part in char_class[c] || c == '\\'
		if c >= 0x80 {
			r, _ := utf8.decode_rune(text[i:])
			bad = p_is_id(p, r, true)
		}
		if bad { lex_fail(p, i, "Invalid or unexpected token"); return }
	}
	p.tok.end = Pos(i)
	p.pos = i
}

@(private) parse_power_of_two_radix :: proc "contextless" (digits: string, shift: uint) -> f64 {
	v := u64(0)
	dropped := 0
	sticky := false
	for i in 0 ..< len(digits) {
		c := digits[i]
		if c == '_' { continue }
		d := u64(hex_value(c))
		if v >> 58 == 0 { v = v << shift | d } else { dropped += int(shift); sticky |= d != 0 }
	}
	if sticky { v |= 1 }
	f := f64(v)
	for ; dropped >= 512; dropped -= 512 { f *= 0h5ff0_0000_0000_0000 }
	return f * transmute(f64)(u64(1023 + dropped) << 52)
}
