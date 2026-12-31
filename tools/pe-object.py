#!/usr/bin/env python3
import collections, os, struct, sys

USAGE = """usage: tools/pe-object.py LIBRARY OBJECT IMPORTS
Dream writes finished libraries for Windows and no objects, but libday.a needs one and day.dll has parts in C.
This takes such a library apart into a COFF object with the same machine code: what it exports becomes global,
and the block of a thread is asked of `own_block_*`. The directory IMPORTS gets one file of definitions per
imported library and the list `exports`. Whatever is not understood ends the script."""

PLAIN, BRANCH, JUMP, CALL, RET, TRAP, AWAY = range(7)
ENDS = frozenset((JUMP, RET, TRAP, AWAY))
ABS64, ABS32, REL32 = 1, 2, 4
FIRST_IMPORTS = "VirtualAlloc", "VirtualQuery", "AddVectoredExceptionHandler", "RemoveVectoredExceptionHandler", "GetStdHandle", "WriteFile", "TerminateProcess", "FlsFree", "VirtualFree"
PARAMETERS, OWN, SCRATCH, PLACE_OF_BLOCK, BLOCK = 32, "day_own.dll", 64 << 30, 8, 2048
REGISTERS = "rax", "rcx", "rdx", "rbx", None, "rbp", "rsi", "rdi", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15"
PAUSES = {4: "0f1f4000", 5: "0f1f440000", 6: "660f1f440000", 7: "0f1f8000000000", 8: "0f1f840000000000", 14: "660f1f840000000000" "0f1f440000", 15: "660f1f840000000000" "660f1f440000"}
OF_THE_SYSTEM = 0x8, 0x10, 0x30, 0x1478
FIRST = ".rdata$z"


class Odd(Exception): pass


def spread(*ranges): return frozenset(b for r in ranges for b in (r if isinstance(r, (range, tuple)) else (r,)))


ALU = [b for b in range(0x40)]
MODRM = spread(*[b for b in ALU if b & 7 < 4], 0x63, range(0x84, 0x8C), 0x8D, 0x8F, range(0xD0, 0xD4))
MODRM_BYTE = spread(0x6B, 0x80, 0x83, 0xC0, 0xC1, 0xC6)
MODRM_WORD = spread(0x69, 0x81, 0xC7)
BARE = spread(range(0x50, 0x60), 0x90, 0x99, 0xA4, 0xA5, 0xAA, 0xAB, 0xF5, 0xF8, 0xF9)
IMM_BYTE = spread(*[b for b in ALU if b & 7 == 4], 0x6A, 0xA8, range(0xB0, 0xB8))
IMM_WORD = spread(*[b for b in ALU if b & 7 == 5], 0x68, 0xA9)
TWO_BARE = spread(0x05, 0x31, 0xA2, range(0xC8, 0xD0))
TWO_MODRM = spread(0x01, 0x0D, range(0x10, 0x19), 0x1F, range(0x28, 0x30), range(0x40, 0x70), range(0x74, 0x77), range(0x7C, 0x80), range(0x90, 0xA0), 0xA3, 0xA5, 0xAB, 0xAD, 0xAE, 0xAF, 0xB0, 0xB1, 0xB3, range(0xB6, 0xB9), range(0xBB, 0xC2), 0xC3, 0xC7, range(0xD0, 0xFF))
TWO_BYTE = spread(range(0x70, 0x74), 0xA4, 0xAC, 0xBA, 0xC2, 0xC4, 0xC5, 0xC6)
VEX_BYTE = spread(0x70, 0x71, 0x72, 0x73, 0xC2, 0xC4, 0xC5, 0xC6)


def modrm(code, at):
    b = code[at]
    mode, low = b >> 6, b & 7
    if mode == 3: return at + 1, None
    at += 1
    if low == 4:
        base = code[at] & 7
        at += 1
        if mode == 0: return (at + 4 if base == 5 else at), None
    elif low == 5 and mode == 0: return at + 4, at
    return at + (1 if mode == 1 else 4 if mode == 2 else 0), None


def read(code, start):
    at, wide = start, False
    b = code[at]
    while b in (0x66, 0xF2, 0xF3, 0xF0, 0x64, 0x65):
        wide = wide or b == 0x66
        at += 1
        b = code[at]
    plain = at == start
    if b in (0xC4, 0xC5, 0x62):
        if not plain: raise Odd("prefix before a vector instruction")
        if b == 0xC5: space, op, at = 1, code[at + 2], at + 3
        elif b == 0xC4: space, op, at = code[at + 1] & 31, code[at + 3], at + 4
        else: space, op, at = code[at + 1] & 7, code[at + 4], at + 5
        if not 1 <= space <= 3: raise Odd("vector instruction")
        if space == 1 and op == 0x77 and b != 0x62: return at, PLAIN, None
        end, rip = modrm(code, at)
        return end + (space == 3 or space == 1 and op in VEX_BYTE), PLAIN, rip
    rex = 0
    if b & 0xF0 == 0x40:
        rex = b
        at += 1
        b = code[at]
    at += 1
    size = 2 if wide and not rex & 8 else 4
    if b in MODRM:
        end, rip = modrm(code, at)
        return end, PLAIN, rip
    if b in MODRM_BYTE:
        end, rip = modrm(code, at)
        return end + 1, PLAIN, rip
    if b in MODRM_WORD:
        end, rip = modrm(code, at)
        return end + size, PLAIN, rip
    if b in BARE: return at, PLAIN, None
    if b in IMM_BYTE: return at + 1, PLAIN, None
    if b in IMM_WORD: return at + size, PLAIN, None
    if 0xB8 <= b < 0xC0: return at + (8 if rex & 8 else size), PLAIN, None
    if b in (0xF6, 0xF7):
        end, rip = modrm(code, at)
        if code[at] >> 3 & 7 == 1: raise Odd("unknown instruction")
        return end + ((1 if b == 0xF6 else size) if code[at] >> 3 & 7 == 0 else 0), PLAIN, rip
    if b in (0xFE, 0xFF):
        how = code[at] >> 3 & 7
        end, rip = modrm(code, at)
        if how < 2 or b == 0xFF and how in (2, 6): return end, PLAIN, rip
        if b == 0xFF and how == 4: return end, AWAY, rip
        raise Odd("unknown instruction")
    if b == 0x0F:
        b = code[at]
        at += 1
        if 0x80 <= b < 0x90 and plain and not rex: return at + 4, BRANCH, at
        if b == 0x0B and plain: return at, TRAP, None
        if b == 0x01 and code[at] == 0xF9: return at + 1, PLAIN, None
        if b in TWO_BARE: return at, PLAIN, None
        if b in (0x38, 0x3A):
            end, rip = modrm(code, at + 1)
            return end + (b == 0x3A), PLAIN, rip
        if b in TWO_MODRM or b in (0xBC, 0xBD):
            end, rip = modrm(code, at)
            return end, PLAIN, rip
        if b in TWO_BYTE:
            end, rip = modrm(code, at)
            return end + 1, PLAIN, rip
        raise Odd("unknown instruction")
    if plain and not rex:
        if 0x70 <= b < 0x80: return at + 1, BRANCH, at
        if b == 0xEB: return at + 1, JUMP, at
        if b == 0xE9: return at + 4, JUMP, at
        if b == 0xE8: return at + 4, CALL, at
        if b == 0xC3: return at, RET, None
        if b == 0xCC: return at, TRAP, None
        if b == 0xCD and code[at] == 0x29: return at + 1, PLAIN, None
    raise Odd("unknown instruction")


def number(code, at, size): return int.from_bytes(code[at:at + size], "little", signed=True)


def word(data, at, size=4): return int.from_bytes(data[at:at + size], "little")


def text_at(data, at): return data[at:data.index(0, at)].decode()


class Library:
    def __init__(self, data):
        header = word(data, 60)
        if data[:2] != b"MZ" or data[header:header + 6] != b"PE\0\0\x64\x86" or word(data, header + 24, 2) != 0x20B: raise Odd("not an x86-64 library for Windows")
        self.base, self.sections, self.bodies = word(data, header + 48, 8), {}, {}
        for i in range(word(data, header + 6, 2)):
            at = header + 264 + 40 * i
            name, (size, address, in_file, offset) = data[at:at + 8].rstrip(b"\0").decode(), struct.unpack_from("<4I", data, at + 8)
            self.sections[name] = address, size
            self.bodies[name] = data[offset:offset + min(size, in_file)]
        if list(self.sections) != [".text", ".rdata", ".data", ".bss", ".pdata", ".reloc"]: raise Odd("the sections of the program")
        self.directory = lambda i: struct.unpack_from("<2I", data, header + 136 + 8 * i)
        self.functions, table, count = {}, word(data, header + 12), word(data, header + 16)
        names = table + 18 * count
        for i in range(count):
            at = table + 18 * i
            if word(data, at + 12, 2) != 1 or word(data, at + 14, 2) != 0x20 or data[at + 17]: raise Odd("a symbol")
            name = text_at(data, names + word(data, at + 4)) if word(data, at) == 0 else data[at:at + 8].rstrip(b"\0").decode()
            if self.functions.setdefault(word(data, at + 8), name) != name: raise Odd("two names of a function")
        self.fixes = {}
        at, size = self.directory(5)
        at, end = self.offset(".reloc", at), self.offset(".reloc", at) + size
        table = self.bodies[".reloc"]
        while at < end:
            page, length = struct.unpack_from("<2I", table, at)
            for k in range(at + 8, at + length, 2):
                entry = word(table, k, 2)
                if entry >> 12 not in (0, 3, 10): raise Odd("a kind of relocation")
                if entry >> 12: self.fixes[page + (entry & 0xFFF)] = 4 if entry >> 12 == 3 else 8
            at += length
        self.imports, self.slots, self.threads = collections.OrderedDict(), {}, self.offset(".rdata", self.directory(9)[0])
        self.exports, (told, _), (at, _) = {}, self.directory(0), self.directory(1)
        data = self.bodies[".rdata"]
        at = self.offset(".rdata", at)
        while word(data, at):
            library = text_at(data, self.offset(".rdata", word(data, at + 12)))
            names, slot, first = [], word(data, at + 16), self.offset(".rdata", word(data, at))
            while word(data, first, 8):
                names.append(text_at(data, self.offset(".rdata", word(data, first, 8)) + 2))
                self.slots[slot] = library, names[-1]
                slot, first = slot + 8, first + 8
            if library in self.imports: raise Odd("a library twice")
            self.imports[library] = names
            at += 20
        if told:
            count, functions, names, numbers = struct.unpack_from("<4I", data, self.offset(".rdata", told) + 24)
            for i in range(count):
                name = text_at(data, self.offset(".rdata", word(data, self.offset(".rdata", names) + 4 * i)))
                self.exports[word(data, self.offset(".rdata", functions) + 4 * word(data, self.offset(".rdata", numbers) + 2 * i, 2))] = name

    def offset(self, name, address):
        start, size = self.sections[name]
        if not start <= address <= start + size: raise Odd(f"an address outside of {name}")
        return address - start

    def home(self, address):
        for name in (".text", ".rdata", ".data", ".bss"):
            start, size = self.sections[name]
            if start <= address < start + max(size, 1) or name == ".bss" and address == start + size: return name, address - start
        raise Odd(f"the address {address:#x} of nothing")


class Coff:
    def __init__(self):
        self.sections, self.locals, self.globals, self.rows, self.names = [], [], [], collections.defaultdict(list), set()

    def section(self, name, flags, body, align, size=None):
        self.sections.append((name, flags, body, align, len(body) if size is None else size))
        self.names.add(name)

    def symbol(self, name, section, value, is_function, is_global):
        if name in self.names: raise Odd(f"{name} twice")
        self.names.add(name)
        (self.globals if is_global else self.locals).append((name, section, value, is_function))

    def write(self):
        strings, symbols, places = bytearray(4), [], {}
        numbers = {s[0]: i + 1 for i, s in enumerate(self.sections)}

        def add(name, value, section, storage, form):
            field = name.encode()
            if len(field) > 8:
                field = bytes(4) + struct.pack("<I", len(strings))
                strings.extend(name.encode() + b"\0")
            places[name] = len(symbols)
            symbols.append(struct.pack("<8sIhH2B", field, value, section, form, storage, 0))

        used = {target for rows in self.rows.values() for _, _, target, _ in rows}
        for name in numbers: add(name, 0, numbers[name], 3, 0)
        for kept, storage in ((self.locals, 3), (self.globals, 2)):
            for name, section, value, is_function in kept:
                if storage == 2 or name in used: add(name, value, numbers.get(section, 0), storage, 0x20 if is_function or section is None else 0)
        out, headers = bytearray(20 + 40 * len(self.sections)), []
        for name, flags, body, align, size in self.sections:
            body, table = bytearray(body), []
            for at, form, target, extra in sorted(self.rows[name]):
                width = 8 if form == ABS64 else 4
                if form == REL32: extra += 4
                if any(body[at:at + width]): raise Odd("a place that is filled already")
                body[at:at + width] = extra.to_bytes(width, "little", signed=extra < 0)
                table.append(struct.pack("<2IH", at, places[target], form))
            if len(table) > 0xFFFF:
                table.insert(0, struct.pack("<2IH", len(table) + 1, 0, 0))
                flags |= 0x01000000
            place = len(out) if body else 0
            out += body
            rows = len(out) if table else 0
            out += b"".join(table)
            headers.append(struct.pack("<8s6I2HI", name.encode(), 0, 0, size, place, rows, 0, min(len(table), 0xFFFF), 0, flags | align.bit_length() << 20))
        struct.pack_into("<I", strings, 0, len(strings))
        struct.pack_into("<2H3I2H", out, 0, 0x8664, len(self.sections), 0, len(out), len(symbols), 0, 0)
        out[20:20 + 40 * len(headers)] = b"".join(headers)
        return bytes(out) + b"".join(symbols) + bytes(strings)


def end_of(code, start, limit, trap):
    at, ends = start, False
    while at < limit:
        if ends and (not code[at:limit].strip(b"\xcc") or not code[at:limit].strip(b"\0")): return at
        at, kind, field = read(code, at)
        ends = kind in ENDS or kind == CALL and at + number(code, field, 4) == trap
    if at != limit or not ends: raise Odd("a function does not end")
    return at


def asked_block(code, at, register, rows):
    low, high = register & 7, register > 7
    follows = bytes((0x65, 0x4C if high else 0x48, 0x03, 4 | low << 3, 0x25, 0x58, 0, 0, 0, 0x4D if high else 0x48, 0x8B, (0x40 if low == 5 else 0) | low << 3 | low)) + (b"\x24" if low == 4 else b"") + (b"\0" if low == 5 else b"")
    if code[at:at + len(follows)] != follows: raise Odd("a use of the block of a thread")
    rows.append((at + 1, REL32, "own_block_" + REGISTERS[register], -4))
    return at + len(follows)


def called_block(code, start, end): code[start:end] = b"\xe8\0\0\0\0" + bytes.fromhex(PAUSES[end - start - 5])


def take_apart(library):
    code, coff = bytearray(library.bodies[".text"]), Coff()
    order = sorted(library.functions)
    if order[0] != 0: raise Odd("the start of the library")
    head, base, text = order[1], library.base, library.sections[".text"][0]
    parameters = code.rfind(struct.pack("<Q", SCRATCH), 0, head)
    if parameters < 32 or parameters % 8: raise Odd("the start of the library")
    trap = parameters - 8
    sizes = {a: end_of(code, a, b, trap) - a for a, b in zip(order[1:], order[2:] + [len(code)])}
    told = code.find(b"\0\xff\0", parameters + PARAMETERS, head) + 3
    if told < 3 or code[told:head].strip(b"\0").strip(b"\xcc"): raise Odd("the start of the library")
    _, _, _, traps, names, imports, words = struct.unpack_from("<Q6i", code, parameters)
    known = [name for name, _ in (library.slots.get(text + imports + 8 * i, (None, None))[::-1] for i in range(len(FIRST_IMPORTS)))]
    if tuple(known) != FIRST_IMPORTS: raise Odd("what the start of the library is told")
    readable = library.threads
    place_of = lambda offset: library.home(text + offset)
    where = {}
    for key, value in (("traps", traps), ("names", names)):
        where[key] = place_of(value)
        if where[key][0] != ".rdata" or where[key][1] > readable: raise Odd("the table of the traps")

    starts, rows = set(sizes), []
    fixes = {a - text: n for a, n in library.fixes.items() if text <= a < text + len(code)}

    def target(address):
        name, at = library.home(address)
        if name != ".rdata": return name, at
        if address in library.slots:
            return "__imp_" + library.slots[address][1], 0
        if at >= readable: raise Odd("an address in the tables of the library")
        return name, at

    for start, size in sizes.items():
        at, end, aims, pairs, asks = start, start + size, set(), [], {}
        while at < end:
            stop, kind, field = read(code, at)
            if stop > end: raise Odd("an instruction leaves its function")
            fixed = [p for p in range(at + 1, stop - 3) if p in fixes]
            if len(fixed) > 1 or fixed and fixes[fixed[0]] != 4: raise Odd("two addresses in one instruction")
            for p in fixed:
                del fixes[p]
                name, add = target(word(code, p) - base)
                if name == ".text":
                    if add not in starts: raise Odd("an address inside a function")
                rows.append((p, ABS32, name, add))
                code[p:p + 4] = bytes(4)
            if field is not None:
                goes = kind in (JUMP, CALL, BRANCH)
                aim = stop + number(code, field, stop - field if goes else 4)
                if goes or 0 <= aim < len(code):
                    if aim not in starts and not start <= aim < end and aim != trap and (kind == CALL or not goes or aim < head): raise Odd("a jump into another function")
                    aims.add(aim)
                else:
                    name, add = target(text + aim)
                    if name.startswith("__imp_") and library.slots[text + aim][0] == OWN:
                        if code[at:stop - 4] == b"\xff\x15":
                            code[at:stop] = b"\xe8\0\0\0\0\x90"
                            rows.append((at + 1, REL32, name[6:], -4))
                        elif stop - at == 7 and code[at] & 0xFB == 0x48 and code[at + 1] == 0x8B:
                            code[at + 1], code[field:stop] = 0x8D, bytes(4)
                            rows.append((field, REL32, name[6:], -4))
                        else: raise Odd("a use of an own function")
                    else:
                        if name == ".bss" and add < 64: asks[at] = add
                        else: rows.append((field, REL32, name, add - (stop - field)))
                        code[field:field + 4] = bytes(4)
            pairs.append((at, stop))
            at = stop
        for (a, b), (c, _), (_, d) in zip(pairs, pairs[1:], pairs[2:]):
            if not rows or code[a + 1] != 0x8B or code[a] & 0xFB != 0x48 or code[a + 2] & 0xC7 != 5 or asks.get(a) != PLACE_OF_BLOCK: continue
            del asks[a]
            at = len(rows)
            if asked_block(code, b, (code[a] & 4) << 1 | code[a + 2] >> 3 & 7, rows) != d or {b, d - 1, c} & aims: raise Odd("a use of the block of a thread")
            rows[at] = (a + 1, *rows[at][1:])
            called_block(code, a, d)
        if asks: raise Odd("a word of the process")
        if any(code[a] == 0x65 and word(code, b - 4) not in OF_THE_SYSTEM for a, b in pairs): raise Odd("a use of the block of a thread")
    if any(at >= head for at in fixes): raise Odd("an address in no instruction")

    data = {".rdata": bytearray(library.bodies[".rdata"][:readable]), ".data": bytearray(library.bodies[".data"])}
    for address, n in sorted(library.fixes.items()):
        if text <= address < text + len(code): continue
        name, at = library.home(address)
        if name == ".rdata" and at >= readable: continue
        if n != 8 or name not in data: raise Odd("an address in the data")
        goal, add = target(word(data[name], at, 8) - base)
        if goal == ".text":
            owner = max(a for a in sizes if a <= add)
            if add >= owner + sizes[owner]: raise Odd("an address of no function")
        coff.rows[name].append((at, ABS64, goal, add))
        data[name][at:at + 8] = bytes(8)

    exported = {a - text: name for a, name in library.exports.items()}
    tells = {16: where["traps"], 20: where["names"], 24: (FIRST, 0), 28: place_of(words)}
    if tells[28] != (".bss", 64): raise Odd("the words of the process")
    if not exported or not set(exported) <= starts: raise Odd("what the library exports")
    at = 0
    for register in (5, 0, 0):
        at = code.find(b"\x5a\x65\x48\x03", at, parameters) + 1
        if not at: raise Odd("the start of the library")
        called_block(code, at, asked_block(code, at, register, rows))
    if code.find(b"\x5a\x65\x48\x03", at, parameters) >= 0: raise Odd("the start of the library")
    start, end = (word(library.bodies[".rdata"], readable + 8 * i, 8) - base for i in range(2))
    (home, at), rest = library.home(start), word(library.bodies[".rdata"], readable + 32)
    words_of_block = coff.rows[".data"].pop() if coff.rows[".data"] else None
    if home != ".data" or end - start + rest != BLOCK or words_of_block != (at + 80, ABS64, ".bss", 64) or data[".data"][at:].strip(b"\0"): raise Odd("the block of a thread")
    del data[".data"][at:]
    if any(row[0] >= at for row in coff.rows[".data"]): raise Odd("the block of a thread")
    if not coff.rows[".data"]: del coff.rows[".data"]
    for at, (name, add) in sorted(tells.items()):
        code[parameters + at:parameters + at + 4] = bytes(4)
        rows.append((parameters + at, REL32, name, add + parameters + at))

    coff.section(".text", 0x60000020, bytes(code), 64)
    coff.section(".rdata", 0x40000040, bytes(data[".rdata"]), 64)
    if data[".data"]: coff.section(".data", 0xC0000040, bytes(data[".data"]), 64)
    elif coff.rows.pop(".data", None): raise Odd("an address in the data")
    coff.section(".bss", 0xC0000080, b"", 4096, library.sections[".bss"][1])
    coff.section(FIRST, 0x40000040, bytes(8 * len(FIRST_IMPORTS)), 8)
    coff.rows[FIRST] = [(8 * i, ABS64, name, 0) for i, name in enumerate(FIRST_IMPORTS)]
    coff.symbol("dream_blocks", ".bss", 0, False, True)
    coff.symbol("dream_windows_begin", ".text", 0, True, True)
    for a in sizes: coff.symbol(exported.get(a, library.functions[a]), ".text", a, True, a in exported)
    coff.rows[".text"] = rows
    for name in sorted({r[2] for rows in coff.rows.values() for r in rows} - coff.names): coff.symbol(name, None, 0, False, True)
    return coff.write(), sorted(exported.values())


def main():
    if len(sys.argv) != 4: sys.exit(USAGE)
    whole, out, folder = sys.argv[1:]
    with open(whole, "rb") as f: data = f.read()
    try:
        library = Library(data)
        made, exported = take_apart(library)
    except (Odd, IndexError, KeyError, OverflowError, ValueError, struct.error) as why:
        if os.environ.get("TRACE"): raise
        sys.exit(f"{whole} is not understood: {type(why).__name__ if not isinstance(why, Odd) else ''} {why}")
    with open(out, "wb") as f: f.write(made)
    for name, functions in library.imports.items():
        if name == OWN: continue
        with open(os.path.join(folder, name[:-4] + ".def"), "w") as f: f.write("\n".join([f"LIBRARY {name}", "EXPORTS", *functions, ""]))
    with open(os.path.join(folder, "exports"), "w") as f: f.write("\n".join(exported + [""]))


if __name__ == "__main__": main()
