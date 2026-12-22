package parse262

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import day "../../src"

Case :: struct { module, strict, sloppy, raw, negative: bool }

front_matter :: proc(text: string) -> (c: Case) {
	c.strict, c.sloppy = true, true
	from := strings.index(text, "/*---")
	to := strings.index(text, "---*/")
	if from < 0 || to < 0 { return }
	meta := text[from:to]
	if at := strings.index(meta, "flags:"); at >= 0 {
		flags := meta[at:]
		if end := strings.index_byte(flags, ']'); end >= 0 { flags = flags[:end] }
		c.raw = strings.contains(flags, "raw")
		c.module = strings.contains(flags, "module")
		if c.raw || c.module || strings.contains(flags, "noStrict") { c.strict = false }
		if strings.contains(flags, "onlyStrict") { c.sloppy = false }
	}
	if at := strings.index(meta, "negative:"); at >= 0 { c.negative = strings.contains(meta[at:], "phase: parse") }
	return
}

check :: proc(path, text: string, goal: day.Parse_Goal, strict, negative: bool) -> bool {
	arena: virtual.Arena
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	src := day.Source{name = path, text = text}
	_, err := day.parse(&src, {goal = goal, strict = strict})
	e, rejected := err.?
	if rejected == negative { return true }
	if rejected { fmt.printfln("REJECTED %s:%d %s", path, day.line_of(text, e.pos), e.msg) } else { fmt.printfln("ACCEPTED %s%s", path, strict ? " (strict)" : "") }
	return false
}

main :: proc() {
	total, bad, seen := 0, 0, 0
	shard, _ := strconv.parse_int(os.args[1])
	shards, _ := strconv.parse_int(os.args[2])
	for root in os.args[3:] {
		w := os.walker_create(root)
		defer os.walker_destroy(&w)
		for info in os.walker_walk(&w) {
			if filepath.ext(info.fullpath) != ".js" || strings.contains(info.fullpath, "_FIXTURE") { continue }
			seen += 1
			if seen % shards != shard { continue }
			data, err := os.read_entire_file(info.fullpath, context.allocator)
			if err != nil { continue }
			text := string(data)
			c := front_matter(text)
			ok := true
			if c.sloppy { ok = check(info.fullpath, text, c.module ? .Module : .Script, false, c.negative) }
			if ok && c.strict { ok = check(info.fullpath, text, .Script, true, c.negative) }
			total += 1
			if !ok { bad += 1 }
			delete(data)
		}
	}
	fmt.eprintfln("%d files, %d wrong", total, bad)
	if bad > 0 { os.exit(1) }
}
