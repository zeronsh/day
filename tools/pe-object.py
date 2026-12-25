#!/usr/bin/env python3
import collections, importlib.util, os, struct, sys

USAGE = """usage: tools/pe-object.py open PROGRAM OBJECT [IMPORTS] [--library]
       tools/pe-object.py close OBJECT COFF
Dream writes finished programs for Windows and no objects. `open` takes such a program apart into an x86-64
ELF object of the shape that tools/settle-elf.py reads, and writes one file of definitions per imported
library into the directory IMPORTS. With --library it takes a library apart: what it exports becomes global,
and the block of a thread is asked of `own_block_*`.
`close` writes such an object as COFF for a linker. Whatever is not understood ends the script."""

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("settle", os.path.join(os.path.dirname(os.path.abspath(__file__)), "settle-elf.py"))
settle = importlib.util.module_from_spec(spec)
spec.loader.exec_module(settle)
Odd, ABS64, ABS32, PC32, PLT32 = settle.Odd, settle.ABS64, settle.ABS32, settle.PC32, settle.PLT32

FIRST_IMPORTS = "VirtualAlloc", "VirtualQuery", "AddVectoredExceptionHandler", "SetThreadStackGuarantee", "GetStdHandle", "WriteFile", "TerminateProcess"
FIRST_OF_LIBRARY = "VirtualAlloc", "VirtualQuery", "AddVectoredExceptionHandler", "RemoveVectoredExceptionHandler", "GetStdHandle", "WriteFile", "TerminateProcess", "FlsFree"
PARAMETERS, OWN, SCRATCH, PLACE_OF_BLOCK, BLOCK = 32, "day_own.dll", 64 << 30, 8, 2048
REGISTERS = "rax", "rcx", "rdx", "rbx", None, "rbp", "rsi", "rdi", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15"
PAUSES = {4: "0f1f4000", 5: "0f1f440000", 6: "660f1f440000", 7: "0f1f8000000000", 8: "0f1f840000000000", 14: "660f1f840000000000" "0f1f440000", 15: "660f1f840000000000" "660f1f440000"}
WRITES, USED, RUNS = 1, 2, 4
OF_THE_SYSTEM = 0x8, 0x10, 0x30, 0x1478


def word(data, at, size=4): return int.from_bytes(data[at:at + size], "little")


def text_at(data, at): return data[at:data.index(0, at)].decode()


class Program:
    def __init__(self, data):
        header = word(data, 60)
        if data[:2] != b"MZ" or data[header:header + 6] != b"PE\0\0\x64\x86" or word(data, header + 24, 2) != 0x20B: raise Odd("not an x86-64 program for Windows")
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


class Elf:
    def __init__(self):
        self.sections, self.locals, self.globals, self.rows = [], [], [], collections.defaultdict(list)
        self.index, self.places = {}, {}

    def section(self, name, kind, flags, body, align, size=None):
        self.index[name] = len(self.sections) + 1
        self.sections.append((name, kind, flags, body, align, len(body) if size is None else size))
        self.places[name] = name
        self.locals.append((name, 3, self.index[name], 0, 0, name))

    def symbol(self, name, kind, section, value, size, is_global):
        if name in self.places: raise Odd(f"{name} twice")
        self.places[name] = name
        (self.globals if is_global else self.locals).append((name, kind | (16 if is_global else 0), self.index.get(section, 0), value, size, name))

    def write(self):
        strings, symbols, numbers = bytearray(b"\0"), [bytes(24)], {}
        for name, info, section, value, size, key in self.locals + self.globals:
            numbers[key] = len(symbols)
            at = 0
            if info & 15 != 3:
                at = len(strings)
                strings += name.encode() + b"\0"
            symbols.append(struct.pack("<I2BH2Q", at, info, 0, section, value, size))
        sections = [(n, k, f, b, a, s, 0, 0, 0) for n, k, f, b, a, s in self.sections]
        table = len(sections) + 1
        sections.append((".symtab", 2, 0, b"".join(symbols), 8, 24 * len(symbols), table + 1, len(self.locals) + 1, 24))
        sections.append((".strtab", 3, 0, bytes(strings), 1, len(strings), 0, 0, 0))
        for name, rows in self.rows.items():
            body = b"".join(struct.pack("<2Qq", at, numbers[target] << 32 | kind, add) for at, kind, target, add in sorted(rows))
            sections.append((".rela" + name, 4, 0, body, 8, len(body), table, self.index[name], 24))
        names = bytearray(b"\0")
        places = []
        for s in sections + [(".shstrtab",)]:
            places.append(len(names))
            names += s[0].encode() + b"\0"
        sections.append((".shstrtab", 3, 0, bytes(names), 1, len(names), 0, 0, 0))
        out, headers = bytearray(64), [bytes(64)]
        for (_, kind, flags, body, align, size, link, info, each), name in zip(sections, places):
            out += bytes(-len(out) % align)
            headers.append(struct.pack("<2I4Q2I2Q", name, kind, flags, 0, len(out), size, link, info, align, each))
            out += body
        out += bytes(-len(out) % 8)
        out[:64] = b"\x7fELF\x02\x01\x01" + bytes(9) + struct.pack("<2HI3QI6H", 1, 62, 1, 0, 0, len(out), 0, 64, 0, 0, 64, len(headers), len(headers) - 1)
        return bytes(out) + b"".join(headers)


def end_of(code, start, limit, trap):
    at, ends = start, False
    while at < limit:
        if ends and (not code[at:limit].strip(b"\xcc") or not code[at:limit].strip(b"\0")): return at
        at, kind, field = settle.read(code, at)
        ends = kind in settle.ENDS or kind == settle.CALL and at + settle.number(code, field, 4) == trap
    if at != limit or not ends: raise Odd("a function does not end")
    return at


def asked_block(code, at, register, rows):
    low, high = register & 7, register > 7
    follows = bytes((0x65, 0x4C if high else 0x48, 0x03, 4 | low << 3, 0x25, 0x58, 0, 0, 0, 0x4D if high else 0x48, 0x8B, (0x40 if low == 5 else 0) | low << 3 | low)) + (b"\x24" if low == 4 else b"") + (b"\0" if low == 5 else b"")
    if code[at:at + len(follows)] != follows: raise Odd("a use of the block of a thread")
    rows.append((at + 1, PLT32, "own_block_" + REGISTERS[register], -4))
    return at + len(follows)


def called_block(code, start, end): code[start:end] = b"\xe8\0\0\0\0" + bytes.fromhex(PAUSES[end - start - 5])


def take_apart(program, is_library):
    code, elf = bytearray(program.bodies[".text"]), Elf()
    order = sorted(program.functions)
    if order[0] != 0: raise Odd("the start of the program")
    head, base, text = order[1], program.base, program.sections[".text"][0]
    parameters = code.rfind(struct.pack("<Q", SCRATCH), 0, head) if is_library else (code.rfind(b"fatal: exception 0x\0", 0, head) + 27) // 8 * 8
    if parameters < 32 or parameters % 8: raise Odd("the start of the program")
    trap = parameters - 8 if is_library else None
    sizes = {a: end_of(code, a, b, trap) - a for a, b in zip(order[1:], order[2:] + [len(code)])}
    told = code.find(b"\0\xff\0", parameters + PARAMETERS, head) + 3
    if told < 3 or code[told:head].strip(b"\0").strip(b"\xcc"): raise Odd("the start of the program")
    _, _, entry, traps, names, imports, words = struct.unpack_from("<Q6i", code, parameters)
    first_imports = FIRST_OF_LIBRARY if is_library else FIRST_IMPORTS
    known = [name for name, _ in (program.slots.get(text + imports + 8 * i, (None, None))[::-1] for i in range(len(first_imports)))]
    if tuple(known) != first_imports or not is_library and entry not in sizes: raise Odd("what the start of the program is told")
    readable = program.threads
    place_of = lambda offset: program.home(text + offset)
    where = {}
    for key, value in (("traps", traps), ("names", names)):
        where[key] = place_of(value)
        if where[key][0] != ".rdata" or where[key][1] > readable: raise Odd("the table of the traps")

    starts, rows = set(sizes), []
    fixes = {a - text: n for a, n in program.fixes.items() if text <= a < text + len(code)}

    def target(address):
        name, at = program.home(address)
        if name != ".rdata": return name, at
        if address in program.slots:
            library, function = program.slots[address]
            return "__imp_" + function, 0
        if at >= readable: raise Odd("an address in the tables of the program")
        return ".rodata", at

    for start, size in sizes.items():
        at, end, aims, pairs, asks = start, start + size, set(), [], {}
        while at < end:
            stop, kind, field = settle.read(code, at)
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
                goes = kind in (settle.JUMP, settle.CALL, settle.BRANCH)
                aim = stop + settle.number(code, field, stop - field if goes else 4)
                if goes or 0 <= aim < len(code):
                    if aim not in starts and not start <= aim < end and aim != trap and (kind == settle.CALL or not goes or aim < head): raise Odd("a jump into another function")
                    aims.add(aim)
                else:
                    name, add = target(text + aim)
                    if name.startswith("__imp_") and program.slots[text + aim][0] == OWN:
                        if code[at:stop - 4] == b"\xff\x15":
                            code[at:stop] = b"\xe8\0\0\0\0\x90"
                            rows.append((at + 1, PLT32, name[6:], -4))
                        elif stop - at == 7 and code[at] & 0xFB == 0x48 and code[at + 1] == 0x8B:
                            code[at + 1], code[field:stop] = 0x8D, bytes(4)
                            rows.append((field, PC32, name[6:], -4))
                        else: raise Odd("a use of an own function")
                    else:
                        if is_library and name == ".bss" and add < 64: asks[at] = add
                        else: rows.append((field, PC32, name, add - (stop - field)))
                        code[field:field + 4] = bytes(4)
            pairs.append((at, stop))
            at = stop
        if not is_library: continue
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

    data = {".rodata": bytearray(program.bodies[".rdata"][:readable]), ".data": bytearray(program.bodies[".data"])}
    first, limit = program.sections[".rdata"][0], program.sections[".data"][0]
    for address, n in sorted(program.fixes.items()):
        if text <= address < text + len(code): continue
        name, at = program.home(address)
        if name == ".rdata" and at >= readable: continue
        name = ".rodata" if name == ".rdata" else name
        if n != 8 or name not in data: raise Odd("an address in the data")
        goal, add = target(word(data[name], at, 8) - base)
        if goal == ".text":
            owner = max(a for a in sizes if a <= add)
            if add >= owner + sizes[owner]: raise Odd("an address of no function")
        elf.rows[name].append((at, ABS64, goal, add))
        data[name][at:at + 8] = bytes(8)

    exported = {a - text: name for a, name in program.exports.items()} if is_library else {}
    tells = {16: (".rodata", where["traps"][1]), 20: (".rodata", where["names"][1]), 24: ("first_imports", 0), 28: place_of(words)}
    if tells[28] != (".bss", 64) and is_library or tells[28][0] != ".bss": raise Odd("the words of the process")
    if is_library:
        if not exported or not set(exported) <= starts: raise Odd("what the library exports")
        at = 0
        for register in (5, 0, 0):
            at = code.find(b"\x5a\x65\x48\x03", at, parameters) + 1
            if not at: raise Odd("the start of the library")
            called_block(code, at, asked_block(code, at, register, rows))
        if code.find(b"\x5a\x65\x48\x03", at, parameters) >= 0: raise Odd("the start of the library")
        start, end = (word(program.bodies[".rdata"], readable + 8 * i, 8) - base for i in range(2))
        (home, at), rest = program.home(start), word(program.bodies[".rdata"], readable + 32)
        words_of_block = elf.rows[".data"].pop() if elf.rows[".data"] else None
        if home != ".data" or end - start + rest != BLOCK or words_of_block != (at + 80, ABS64, ".bss", 64) or data[".data"][at:].strip(b"\0"): raise Odd("the block of a thread")
        del data[".data"][at:]
        if any(row[0] >= at for row in elf.rows[".data"]): raise Odd("the block of a thread")
        if not elf.rows[".data"]: del elf.rows[".data"]
    else: tells[12] = program.functions[entry], 0
    for at, (name, add) in sorted(tells.items()):
        code[parameters + at:parameters + at + 4] = bytes(4)
        rows.append((parameters + at, PC32, name, add + parameters + at))

    elf.section(".text", 1, USED | RUNS, bytes(code), 64)
    elf.section(".rodata", 1, USED, bytes(data[".rodata"]), 64)
    if data[".data"]: elf.section(".data", 1, USED | WRITES, bytes(data[".data"]), 64)
    elif elf.rows.pop(".data", None): raise Odd("an address in the data")
    elf.section(".bss", 8, USED | WRITES, b"", 4096, program.sections[".bss"][1])
    own = 8 * len(first_imports)
    more = bytes(32) + bytes(program.bodies[".rdata"][readable + 32:readable + 40])
    elf.section(".data.rel.ro", 1, USED | WRITES, bytes(own) + (b"" if is_library else more), 8)
    elf.rows[".data.rel.ro"] = [(8 * i, ABS64, name, 0) for i, name in enumerate(first_imports)]
    elf.symbol("first_imports", 1, ".data.rel.ro", 0, own, False)
    if is_library: elf.symbol("dream_blocks", 1, ".bss", 0, 64, True)
    else:
        for i in range(3):
            goal, add = program.home(word(program.bodies[".rdata"], readable + 8 * i, 8) - base)
            if goal != ".bss": raise Odd("the blocks of the threads")
            elf.rows[".data.rel.ro"].append((own + 8 * i, ABS64, goal, add))
        elf.symbol("_tls_used", 1, ".data.rel.ro", own, 40, True)
    elf.symbol("dream_windows_begin", 2, ".text", 0, head, True)
    for a, size in sizes.items(): elf.symbol(exported.get(a, program.functions[a]), 2, ".text", a, size, a in exported)
    elf.rows[".text"] = rows
    for name in sorted({r[2] for rows in elf.rows.values() for r in rows} - set(elf.places)): elf.symbol(name, 0, None, 0, 0, True)
    return elf.write(), sorted(exported.values())


def close(data):
    obj = settle.Object(data)
    kinds = {".text": (".text", 0x60000020), ".rodata": (".rdata", 0x40000040), ".data.rel.ro": (".rdata", 0x40000040), ".data": (".data", 0xC0000040), ".bss": (".bss", 0xC0000080)}
    sections = [(i, *kinds[name]) for i, name in enumerate(obj.names) if name in kinds]
    if any(s[2] & USED and name not in kinds for name, s in zip(obj.names, obj.sections)): raise Odd("a section")
    numbers = {i: n + 1 for n, (i, _, _) in enumerate(sections)}
    strings, symbols, places = bytearray(4), [], {}

    def add(key, name, value, section, kind, form):
        field = name.encode()
        if len(field) > 8:
            field = bytes(4) + struct.pack("<I", len(strings))
            strings.extend(name.encode() + b"\0")
        places[key] = len(symbols)
        symbols.append(struct.pack("<8sIh H2B", field, value, section, form, kind, 0))

    used = {s for _, rows in obj.relocations.values() for _, _, s, _ in rows}
    for i, s in enumerate(obj.symbols):
        kind, bound, section = s[1] & 15, s[1] >> 4, s[3]
        if kind == 3 and section in numbers: add(i, sections[numbers[section] - 1][1], 0, numbers[section], 3, 0)
        elif bound or i in used: add(i, obj.name(s).decode(), s[4], numbers.get(section, 0), 2 if bound else 3, 0x20 if kind == 2 or section == 0 else 0)
    bodies = []
    for i, name, flags in sections:
        s, body, table = obj.sections[i], bytearray(obj.bodies[i]), []
        for at, kind, symbol, extra in obj.relocations.get(i, (0, ()))[1]:
            size, form = {ABS64: (8, 1), ABS32: (4, 2), PC32: (4, 4), PLT32: (4, 4)}[kind]
            if form == 4: extra += 4
            if any(body[at:at + size]): raise Odd("a place that is filled already")
            body[at:at + size] = extra.to_bytes(size, "little", signed=extra < 0)
            table.append(struct.pack("<2IH", at, places[symbol], form))
        if len(table) > 0xFFFF:
            table.insert(0, struct.pack("<2IH", len(table) + 1, 0, 0))
            flags |= 0x01000000
        align = min(max(s[8], 1), 8192)
        bodies.append((name, flags | align.bit_length() << 20, bytes(body) if s[1] != 8 else b"", s[5], table))
    out, headers = bytearray(20 + 40 * len(bodies)), []
    for name, flags, body, size, table in bodies:
        at = len(out) if body else 0
        out += body
        rows = len(out) if table else 0
        out += b"".join(table)
        headers.append(struct.pack("<8s6I2HI", name.encode(), 0, 0, size, at, rows, 0, min(len(table), 0xFFFF), 0, flags))
    struct.pack_into("<I", strings, 0, len(strings))
    struct.pack_into("<2H3I2H", out, 0, 0x8664, len(bodies), 0, len(out), len(symbols), 0, 0)
    out[20:20 + 40 * len(headers)] = b"".join(headers)
    return bytes(out) + b"".join(symbols) + bytes(strings)


def main():
    words = [w for w in sys.argv[1:] if w != "--library"]
    if len(words) not in (3, 4) or words[0] not in ("open", "close"): sys.exit(USAGE)
    with open(words[1], "rb") as f: data = f.read()
    try:
        if words[0] == "close": made = close(data)
        else:
            program = Program(data)
            made, exported = take_apart(program, "--library" in sys.argv)
    except (Odd, IndexError, KeyError, OverflowError, ValueError, struct.error) as why:
        if os.environ.get("TRACE"): raise
        sys.exit(f"{words[1]} is not understood: {type(why).__name__ if not isinstance(why, Odd) else ''} {why}")
    with open(words[2], "wb") as f: f.write(made)
    if len(words) < 4: return
    for library, names in program.imports.items():
        if library == OWN: continue
        with open(os.path.join(words[3], library[:-4] + ".def"), "w") as f: f.write("\n".join([f"LIBRARY {library}", "EXPORTS", *names, ""]))
    if exported:
        with open(os.path.join(words[3], "exports"), "w") as f: f.write("\n".join(exported + [""]))


if __name__ == "__main__": main()
