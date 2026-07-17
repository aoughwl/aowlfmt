## format.nim — orchestration: apply the layout rules, then PROVE the result is
## semantically identical to the input via the AIF gate. If the proof fails (or
## the input didn't parse), return the original text unchanged.
##
## The result also reports what happened so the CLI can pick an exit code and
## the LSP layer can decide whether to offer an edit.

import rules, aifgate

type
  FormatStatus* = enum
    fsUnchanged,     ## already formatted (or empty) — nothing to do
    fsFormatted,     ## rules applied and verified safe
    fsUnsafe,        ## rules changed the AIF — reverted to the original
    fsUnparseable    ## the input itself didn't parse — left untouched

  FormatResult* = object
    text*: string          ## the text to use (formatted, or original on revert)
    status*: FormatStatus
    reason*: string        ## why, when unsafe/unparseable

proc formatText*(g: Gate; src: string; opts: FormatOpts): FormatResult =
  let formatted = applyRules(src, opts)
  if formatted == src:
    return FormatResult(text: src, status: fsUnchanged, reason: "")
  var originalParsed = false
  let reason = semanticallyEqual(g, src, formatted, originalParsed)
  if not originalParsed:
    # We won't reformat a file we can't prove things about.
    return FormatResult(text: src, status: fsUnparseable,
                        reason: "input does not parse")
  if reason.len == 0:
    return FormatResult(text: formatted, status: fsFormatted, reason: "")
  return FormatResult(text: src, status: fsUnsafe, reason: reason)

proc formatIsStable*(g: Gate; src: string; opts: FormatOpts): bool =
  ## Idempotence self-check: formatting an already-formatted file is a no-op.
  let once = formatText(g, src, opts)
  if once.status == fsUnsafe or once.status == fsUnparseable: return true
  let twice = applyRules(once.text, opts)
  return twice == once.text
