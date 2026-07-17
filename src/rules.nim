## rules.nim — the layout transforms aowlfmt applies to source text.
##
## Every rule here is WHITESPACE-ONLY and line-oriented: it never touches the
## interior of a token, a string, or a comment. That is the design contract —
## a formatter must not change what the program means. The `aifgate` module is
## the belt-and-braces proof of that: any rule output whose AIF differs from the
## input's is thrown away. So the rules can be pragmatic; the gate keeps them
## honest.
##
## Rules are pure `string -> string` and composable. `formatText` (in
## format.nim) sequences them and then verifies the whole result.

import std/strutils

type
  FormatOpts* = object
    maxBlankLines*: int    ## cap on consecutive blank lines (default 1)
    finalNewline*: bool    ## ensure exactly one trailing newline (default true)
    trimTrailing*: bool    ## strip trailing spaces/tabs on each line (default true)
    tabWidth*: int         ## if > 0, convert leading-indent tabs to N spaces
    trimLeadingBlanks*: bool ## drop blank lines at the very top of the file

proc defaultOpts*(): FormatOpts =
  FormatOpts(maxBlankLines: 1, finalNewline: true, trimTrailing: true,
             tabWidth: 0, trimLeadingBlanks: true)

# --- line splitting that PRESERVES the exact newline structure --------------
# std/splitLines drops the terminator; we need to rebuild the file faithfully,
# so we track whether the source ended with a newline.

proc endsWithNewline(src: string): bool =
  src.len > 0 and src[src.len - 1] == '\n'

proc splitKeep(src: string): seq[string] =
  ## Split into logical lines WITHOUT their trailing '\n'. A final empty element
  ## is produced iff the source ends in '\n' — we drop it and remember the flag.
  result = @[]
  var cur = ""
  for i in 0 ..< src.len:
    let c = src[i]
    if c == '\n':
      result.add cur
      cur = ""
    elif c == '\r':
      discard                 # normalise CRLF -> LF by dropping the CR
    else:
      cur.add c
  if cur.len > 0:
    result.add cur

# --- individual rules -------------------------------------------------------

proc rstripLine(ln: string): string =
  var e = ln.len
  while e > 0 and (ln[e - 1] == ' ' or ln[e - 1] == '\t'): dec e
  substr(ln, 0, e - 1)

proc leadingTabsToSpaces(ln: string; width: int): string =
  ## Expand ONLY the run of tabs at the start of the line to `width` spaces each.
  ## Interior tabs (rare, usually alignment) are left for the gate to judge.
  var i = 0
  var pad = 0
  while i < ln.len and ln[i] == '\t':
    pad = pad + width
    inc i
  if i == 0: return ln
  var s = ""
  for _ in 0 ..< pad: s.add ' '
  s.add substr(ln, i, ln.len - 1)
  return s

# --- the composed pass ------------------------------------------------------

proc applyRules*(src: string; opts: FormatOpts): string =
  var lines = splitKeep(src)
  # per-line transforms
  for i in 0 ..< lines.len:
    var ln = lines[i]
    if opts.tabWidth > 0:
      ln = leadingTabsToSpaces(ln, opts.tabWidth)
    if opts.trimTrailing:
      ln = rstripLine(ln)
    lines[i] = ln
  # collapse runs of blank lines
  var kept: seq[string] = @[]
  var blankRun = 0
  var seenContent = false
  for i in 0 ..< lines.len:
    let isBlank = lines[i].len == 0
    if isBlank:
      if not seenContent and opts.trimLeadingBlanks:
        continue                       # drop leading blank lines
      inc blankRun
      if opts.maxBlankLines >= 0 and blankRun > opts.maxBlankLines:
        continue
      kept.add lines[i]
    else:
      seenContent = true
      blankRun = 0
      kept.add lines[i]
  # drop trailing blank lines (the final-newline rule re-adds exactly one \n)
  while kept.len > 0 and kept[kept.len - 1].len == 0:
    kept.setLen(kept.len - 1)
  # rejoin
  var res = ""
  for i in 0 ..< kept.len:
    if i > 0: res.add "\n"
    res.add kept[i]
  if opts.finalNewline:
    if res.len > 0: res.add "\n"
  else:
    if endsWithNewline(src) and res.len > 0: res.add "\n"
  return res

# --- range mode -------------------------------------------------------------
# Format ONLY the lines in a 1-based inclusive [lo, hi] window, leaving every
# other byte identical. The whole-file concerns (blank-run collapse, leading
# blank drop, final-newline enforcement, CRLF normalisation) are deliberately
# NOT applied here: a range format is an editor-local edit and must not perturb
# lines the caller didn't select. Only the per-line transforms — leading tab
# expansion and trailing-whitespace strip — run, and only inside the window.

proc applyRangeRules*(src: string; opts: FormatOpts; lo, hi: int): string =
  var res = ""
  var i = 0
  var lineNo = 1
  while i < src.len:
    # Scan to the end of this line (index of '\n', or end of source).
    var j = i
    while j < src.len and src[j] != '\n': inc j
    let hasNL = j < src.len
    # Peel a trailing '\r' into the terminator so CRLF endings survive exactly
    # and trailing-ws strip acts on the real content, not on the '\r'.
    var contentEnd = j
    let isCRLF = hasNL and contentEnd > i and src[contentEnd - 1] == '\r'
    if isCRLF: dec contentEnd
    var content = substr(src, i, contentEnd - 1)
    if lineNo >= lo and lineNo <= hi:
      if opts.tabWidth > 0:
        content = leadingTabsToSpaces(content, opts.tabWidth)
      if opts.trimTrailing:
        content = rstripLine(content)
    res.add content
    if hasNL:
      if isCRLF: res.add '\r'
      res.add '\n'
    inc lineNo
    i = j + 1
    if not hasNL: break
  return res
