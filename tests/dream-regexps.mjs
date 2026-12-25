import { execFileSync } from 'node:child_process'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const [engine, first = '1', last = '100'] = process.argv.slice(2)
const PATTERNS = 60, TEXTS = 6
const SETS = ['\\w', '[a-z]', '[a-z0-9._%+-]', '[^@]', '[^,:]', '.', '\\d', '[a-c]', '[ab\\s]', '[^\\n@]', '[a-zA-Z0-9]', '\\S',
  '[\u0430-\u044f]', '[\u0430-\u044f\u0451]', '[^\u0430-\u044f]', '[\u4e00-\u9fff]', '[^\u4e00-\u9fff]', '[a-z\u0410-\u044f\u0451\u0401]', '\\D', '\\W', '[^a\u0101\u4f60]', '[\u00e9\u0101]', '[a\u0100-\u0200\u0300-\u0400\u0430-\u0440\u4e00-\u9fff]']
const MARKS = ['@', ':', ',', '=', '#', '\\.', '-', ';', '[@]', '(@)', '(?:,)', '@x', 'a', '\\n', '\u0436', '\u4f60', '\u0436\u0430']
const COUNTS = ['+', '+', '+', '{2,}', '{3,}', '+?', '*', '{1,4}', '{17,}']
const BETWEEN = ['', '', '', '', '\\b', '(?=.)', '(?!b)', '(?<=a)', '^']
const FLAGS = ['', '', 'i', 'm', 'g', 'y', 's', 'gi', 'u', 'd', 'iu']
const LETTERS = ['ab@', 'abc,: ', 'ab.@x\n', 'a1-=#;', 'abcdefghijklmnop @', 'aaaaaaaaaaaaaaaaaaaaaaaaaaa@b', 'ab\u00e9@,', 'ab\u0101@',
  '\u0430\u0431\u0436', '\u0430\u0431\u0436\u0451 ,@', '\u0430\u0410\u0436a@\n', '\u4f60\u597da, ', '\u4f60\u0436\ud83d\ude00\ude00a', '\u0430\u0430\u0430\u0430\u0430\u0430\u0430\u0430\u0430\u0430\u0430\u0430\u0430\u0430\u0430\u0430\u0430\u0430@\u0436']
const LENGTHS = [0, 1, 3, 8, 9, 15, 16, 17, 31, 40, 90, 200]

function dice(seed) {
  let x = seed * 2654435761 >>> 0 || 1
  const below = n => {
    x ^= x << 13; x >>>= 0; x ^= x >>> 17; x ^= x << 5; x >>>= 0
    return x % n
  }
  return { below, pick: list => list[below(list.length)] }
}

function pattern({ below, pick }) {
  const run = () => {
    const inner = pick(SETS) + pick(COUNTS)
    return pick([inner, inner, inner, `(${inner})`, `(?:${inner})`, `(?<n${below(1e9)}>${inner})`])
  }
  const tail = pick(['', '', pick(SETS) + pick(COUNTS), pick(SETS), 'b', '\\1', '$', '\\b',
    `(?:${pick(SETS)}+${pick(MARKS)})*`, `|${pick(SETS)}${pick(MARKS)}`, run() + pick(MARKS)])
  let whole = pick(BETWEEN) + run() + pick(BETWEEN) + pick(MARKS) + tail
  if (below(8) === 0) whole = `(?:${whole})${pick(['', '+', '{2}'])}`
  return below(12) === 0 ? pick(['x|', '^']) + whole : whole
}

function text({ pick }) {
  const [length, letters] = [pick(LENGTHS), pick(LETTERS)]
  return Array.from({ length }, () => pick([...letters])).join('')
}

function answers(cases) {
  const lines = []
  for (const [source, flags, texts] of cases) for (const text of texts) {
    const re = new RegExp(source, flags), all = []
    for (let turn = 0; turn < 4; turn++) {
      const found = re.exec(text)
      all.push(found && [found.index, ...found])
      if (!found || !re.global && !re.sticky) break
      if (found[0] === '') re.lastIndex++
    }
    lines.push(JSON.stringify([all, text.replace(re, '<$1>'), text.search(re), re.test(text), String(re), re.flags, text.slice(0, 2).replace(re, ''), text.slice(0, 2).replace(re, 'b')]))
  }
  return lines
}

const room = mkdtempSync(join(tmpdir(), 'regexps-')), file = join(room, 'cases.js')
let matches = 0, hits = 0, different = 0
for (let seed = +first; seed <= +last; seed++) {
  const d = dice(seed), cases = []
  while (cases.length < PATTERNS) {
    const [source, flags] = [pattern(d), d.pick(FLAGS)]
    try { new RegExp(source, flags) } catch { continue }
    cases.push([source, flags, Array.from({ length: TEXTS }, () => text(d))])
  }
  writeFileSync(file, `${answers}\nconsole.log(answers(${JSON.stringify(cases)}).join("\\n"))`)
  const wanted = answers(cases)
  let got
  try { got = execFileSync(engine, [file], { encoding: 'utf8', timeout: 20000 }).split('\n') } catch (e) { got = [`failed ${e.signal} ${e.stderr}`] }
  matches += wanted.length
  hits += wanted.filter(line => !line.startsWith('[[null]')).length
  for (const [i, line] of wanted.entries()) if (got[i] !== line && ++different < 6) {
    const [source, flags, texts] = cases[Math.floor(i / TEXTS)]
    console.log(`seed ${seed}: /${source}/${flags} on ${JSON.stringify(texts[i % TEXTS])}\n  got    ${got[i]}\n  wanted ${line}`)
  }
}
rmSync(room, { recursive: true })
console.log(`${matches} matches, ${hits} hits, ${different} differ`)
process.exit(different ? 1 : 0)
