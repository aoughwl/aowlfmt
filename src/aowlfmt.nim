## aowlfmt — a verified layout formatter for Nim/aowl source.
##
## aowlfmt normalises whitespace/layout (trailing spaces, blank-line runs, the
## final newline, optional tab→space indentation) and then PROVES it changed
## nothing but layout by round-tripping the file through aowlparser and comparing
## the AIF. If the proof fails the file is left exactly as it was. It never
## reimplements the lexer or parser — that is aowlparser's job (see aifgate.nim).
##
## Usage:
##   aowlfmt <file>...              print the formatted text to stdout
##   aowlfmt <file>... --write      rewrite each file in place (only if changed)
##   aowlfmt <file>... --check      exit 1 if any file is not already formatted
##   aowlfmt --stdin [--filename:N] format text read from stdin -> stdout
##
## Options:
##   --parser:PATH      aowlparser binary (default $AOWLPARSER or the bundled path)
##   --max-blank:N      cap consecutive blank lines (default 1)
##   --tab-width:N      convert leading-indent tabs to N spaces (default 0 = off)
##   --no-final-newline do not enforce a trailing newline
##   --keep-leading     keep blank lines at the top of the file
##   --range:LO,HI      format ONLY lines LO..HI (1-based inclusive); every other
##                      line is left byte-identical (used by aowllsp rangeFormatting)

import std/[syncio, envvars, cmdline, strutils]
import rules, aifgate, format

proc defaultParserBin(): string =
  var p = ""
  try:
    p = getEnv("AOWLPARSER")
  except:
    p = ""
  if p.len == 0:
    p = "/home/savant/aifparser/bin/aowlparser"
  return p

type
  Cli = object
    files: seq[string]
    doWrite: bool
    doCheck: bool
    useStdin: bool
    filename: string
    parser: string
    hasRange: bool
    rangeLo: int
    rangeHi: int
    opts: FormatOpts

proc readSource(file: string; ok: var bool): string =
  ok = true
  try:
    result = readFile(file)
  except:
    ok = false
    result = ""

proc loadSource(useStdin: bool; file: string; ok: var bool): string =
  if useStdin:
    ok = true
    try:
      result = readAll(stdin)
    except:
      ok = false
      result = ""
  else:
    result = readSource(file, ok)

proc usage() =
  write stderr, "usage: aowlfmt <file>... [--write|--check]\n"
  write stderr, "       aowlfmt --stdin [--filename:NAME]\n"
  write stderr, "  --parser:PATH       aowlparser binary ($AOWLPARSER)\n"
  write stderr, "  --max-blank:N       cap consecutive blank lines (default 1)\n"
  write stderr, "  --tab-width:N       leading-indent tabs -> N spaces (default off)\n"
  write stderr, "  --no-final-newline  do not enforce a trailing newline\n"
  write stderr, "  --keep-leading      keep blank lines at the top of the file\n"
  write stderr, "  --range:LO,HI       format only lines LO..HI (1-based inclusive)\n"

proc parseIntOr(s: string; fallback: int): int =
  try:
    result = parseInt(strip(s))
  except:
    result = fallback

proc parseRangeArg(s: string; lo, hi: var int): bool =
  ## Parse "LO,HI" into 1-based inclusive bounds. Returns false if malformed.
  var comma = -1
  for i in 0 ..< s.len:
    if s[i] == ',': comma = i; break
  if comma < 0: return false
  let loS = strip(substr(s, 0, comma - 1))
  let hiS = strip(substr(s, comma + 1, s.len - 1))
  try:
    lo = parseInt(loS)
    hi = parseInt(hiS)
  except:
    return false
  return true

proc parseCli(): Cli =
  result = Cli(files: @[], doWrite: false, doCheck: false, useStdin: false,
               filename: "stdin", parser: defaultParserBin(),
               hasRange: false, rangeLo: 0, rangeHi: 0, opts: defaultOpts())
  let args = commandLineParams()
  for a in args:
    if a == "--write": result.doWrite = true
    elif a == "--check": result.doCheck = true
    elif a == "--stdin": result.useStdin = true
    elif a == "--no-final-newline": result.opts.finalNewline = false
    elif a == "--keep-leading": result.opts.trimLeadingBlanks = false
    elif startsWith(a, "--filename:"): result.filename = substr(a, 11, a.len - 1)
    elif startsWith(a, "--parser:"): result.parser = substr(a, 9, a.len - 1)
    elif startsWith(a, "--max-blank:"):
      result.opts.maxBlankLines = parseIntOr(substr(a, 12, a.len - 1), 1)
    elif startsWith(a, "--tab-width:"):
      result.opts.tabWidth = parseIntOr(substr(a, 12, a.len - 1), 0)
    elif startsWith(a, "--range:"):
      var lo = 0
      var hi = 0
      if parseRangeArg(substr(a, 8, a.len - 1), lo, hi):
        result.hasRange = true
        result.rangeLo = lo
        result.rangeHi = hi
      else:
        write stderr, "aowlfmt: bad --range (expected LO,HI): " & a & "\n"
    elif startsWith(a, "--"):
      write stderr, "aowlfmt: unknown option " & a & "\n"
    else:
      result.files.add a

proc reportUnsafe(name: string; r: FormatResult) =
  if r.status == fsUnsafe:
    write stderr, "aowlfmt: " & name & ": left unchanged (" & r.reason & ")\n"
  elif r.status == fsUnparseable:
    write stderr, "aowlfmt: " & name & ": left unchanged (" & r.reason & ")\n"

proc doFormat(g: Gate; src: string; cli: Cli): FormatResult =
  if cli.hasRange:
    return formatRange(g, src, cli.opts, cli.rangeLo, cli.rangeHi)
  return formatText(g, src, cli.opts)

proc main(): int =
  let cli = parseCli()
  let g = newGate(cli.parser)

  if cli.useStdin:
    var ok = false
    let src = loadSource(true, "", ok)
    if not ok:
      write stderr, "aowlfmt: could not read stdin\n"
      return 2
    let r = doFormat(g, src, cli)
    if cli.doCheck:
      return (if r.status == fsFormatted: 1 else: 0)
    write stdout, r.text
    reportUnsafe(cli.filename, r)
    return 0

  if cli.files.len == 0:
    usage()
    return 2

  var anyUnformatted = 0
  var anyError = 0
  for i in 0 ..< cli.files.len:
    let file = cli.files[i]
    var ok = false
    let src = loadSource(false, file, ok)
    if not ok:
      write stderr, "aowlfmt: cannot read " & file & "\n"
      anyError = 1
      continue
    let r = doFormat(g, src, cli)
    if cli.doCheck:
      if r.status == fsFormatted:
        write stdout, file & ": needs formatting\n"
        anyUnformatted = 1
      continue
    if cli.doWrite:
      if r.status == fsFormatted:
        try:
          writeFile(file, r.text)
          write stdout, "formatted " & file & "\n"
        except:
          write stderr, "aowlfmt: cannot write " & file & "\n"
          anyError = 1
      else:
        reportUnsafe(file, r)
    else:
      write stdout, r.text
      reportUnsafe(file, r)

  if anyError != 0: return 2
  if cli.doCheck and anyUnformatted != 0: return 1
  return 0

quit main()
