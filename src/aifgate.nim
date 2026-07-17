## aifgate.nim — the correctness gate between aowlfmt and aowlparser.
##
## THE ONE RULE (same as aowlsuggest): aowlfmt does not reparse Nim. It asks
## aowlparser for the AIF and trusts it. Here we use that AIF as a *proof* that a
## reformatting changed nothing but layout:
##
##   normalize(AIF(original)) == normalize(AIF(formatted))   =>  safe to apply
##
## `normalize` strips the per-node position info (`@…` / `~…` suffixes) that
## reformatting legitimately changes, and collapses whitespace. Both parses use
## the SAME temp path, so the source-path token in the AIF is identical on both
## sides and cancels out — we don't have to model it.
##
## If either parse fails, or the normalized forms differ, the reformat is
## REJECTED and the caller keeps the original text. A formatter that can't prove
## it preserved the program must not touch it.

import std/[syncio, os, paths, dirs]
import aowlkit/subprocess
import aowlkit/tempfile

type
  Gate* = object
    parserBin*: string     ## path to the aowlparser binary

proc newGate*(parserBin: string): Gate =
  Gate(parserBin: parserBin)

proc isInfoChar(c: char): bool =
  (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f') or
  (c >= 'A' and c <= 'F') or c == ',' or c == '+' or c == '-'

proc normalizeAif(aif: string): string =
  ## Strip position-info suffixes (`@…`/`~…`) outside string literals and
  ## collapse all whitespace to single spaces. Deterministic; systematic
  ## over-stripping is harmless because we only ever compare two AIFs produced
  ## the same way.
  var s = ""
  var i = 0
  var inStr = false
  while i < aif.len:
    let c = aif[i]
    if inStr:
      s.add c
      if c == '\\' and i + 1 < aif.len:
        s.add aif[i + 1]; i = i + 2; continue
      if c == '"': inStr = false
      inc i
      continue
    if c == '"':
      inStr = true; s.add c; inc i; continue
    if c == '@' or c == '~':
      inc i
      while i < aif.len and isInfoChar(aif[i]): inc i
      continue
    s.add c
    inc i
  # collapse whitespace
  var res = ""
  var pendingSpace = false
  for j in 0 ..< s.len:
    let c = s[j]
    if c == ' ' or c == '\t' or c == '\n' or c == '\r':
      pendingSpace = true
    else:
      if pendingSpace and res.len > 0: res.add ' '
      pendingSpace = false
      res.add c
  return res

proc aifOf(g: Gate; tmpSrc, tmpOut: string; text: string; ok: var bool): string =
  ## Write `text` to `tmpSrc`, run `aowlparser p tmpSrc tmpOut`, return the
  ## normalized AIF. `ok` is false if the parse could not produce an artifact.
  ok = false
  try:
    writeFile(tmpSrc, text)
  except:
    return ""
  let cap = runCaptured(g.parserBin, @["p", tmpSrc, tmpOut], "", true)
  if not cap.ok:
    return ""
  var raw = ""
  try:
    raw = readFile(tmpOut)
  except:
    return ""
  if raw.len == 0: return ""
  ok = true
  return normalizeAif(raw)

proc semanticallyEqual*(g: Gate; original, formatted: string;
                        originalParsed: var bool): string =
  ## Returns "" if the two texts have identical structure (safe to apply), else
  ## a short reason string. `originalParsed` reports whether the ORIGINAL even
  ## parsed — a file aowlparser can't turn into an AIF is left untouched.
  originalParsed = false
  if g.parserBin.len == 0:
    return "no aowlparser binary configured"
  let src = tempPath("aowlfmt_gate", ".nim")
  let outA = tempPath("aowlfmt_gate_a", ".p.aif")
  let outB = tempPath("aowlfmt_gate_b", ".p.aif")
  var okA = false
  let a = aifOf(g, src, outA, original, okA)
  originalParsed = okA
  var reason = ""
  if not okA:
    reason = "original did not parse"
  else:
    var okB = false
    let b = aifOf(g, src, outB, formatted, okB)
    if not okB:
      reason = "formatted did not parse"
    elif a != b:
      reason = "structure changed"
    else:
      reason = ""
  # best-effort cleanup
  try:
    removeFile(path(src))
    removeFile(path(outA))
    removeFile(path(outB))
  except:
    discard
  return reason
