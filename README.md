# aowlfmt

A **verified layout formatter** for Nim / aowl source, written in Nimony.

aowlfmt normalises whitespace and layout — trailing spaces, runs of blank lines,
the final newline, optional tab→space indentation — and then **proves it changed
nothing but layout** before it will touch your file. It never reimplements the
lexer or parser: that is [aowlparser](https://github.com/aoughwl/aowlparser)'s
job. aowlfmt consumes aowlparser across one seam and uses it as an oracle.

> Status: **safe and shipping.** Certified over the **entire** corpus — the
> 599-file valid set (nimony compiler + nimony stdlib + the full upstream Nim
> stdlib) **plus all ~2890 intentionally-weird programs under `Nim/tests`**
> (3489 files, incl. UTF-8 and raw-non-UTF-8-byte literals): **656 reformatted,
> 0 corrupted, 0 non-idempotent, 0 unparseable.** `tests/safety.sh` samples 400
> of `Nim/tests` by default for a fast run; set `TESTS_LIMIT=3000` for the full
> sweep.

## The one rule: prove, then format

A formatter that can silently change what your program means is worse than no
formatter. aowlfmt's guarantee is mechanical, not aspirational:

```
normalize(AIF(original)) == normalize(AIF(formatted))   ⇒  safe to write
```

For every reformat, aowlfmt asks aowlparser for the **AIF** (its typed
syntax-tree serialisation) of both the original and the candidate output, strips
the per-node position info that layout legitimately moves, and compares. If they
differ — or the input didn't parse in the first place — the reformat is
**rejected** and your file is left byte-for-byte unchanged. See `src/aifgate.nim`.

This is what lets the layout rules be pragmatic: the gate is the safety net. For
example, trailing whitespace *inside a triple-quoted string* is significant, so
trimming it would change the program — the gate catches exactly that and refuses.

## What it does today

- **trailing whitespace** stripped from every line
- **blank-line runs** collapsed to a cap (default 1; `--max-blank:N`)
- **leading blank lines** at the top of the file dropped
- **final newline** enforced (`--no-final-newline` to opt out)
- **CRLF → LF** normalisation
- **leading-indent tabs → spaces** on request (`--tab-width:N`), gate-verified
- **range formatting** (`--range:LO,HI`) — apply the per-line transforms to just
  lines `LO..HI` (1-based inclusive) and leave every other line byte-identical

Token-level spacing (around operators, after commas) is deliberately *not* here
yet: doing it safely needs aowlparser to expose its token stream, so aowlfmt
never has to guess where strings and comments begin. That's the next seam.

## Usage

```sh
aowlfmt <file>...              # print the formatted text to stdout
aowlfmt <file>... --write      # rewrite each file in place (only if changed & safe)
aowlfmt <file>... --check      # exit 1 if any file is not already formatted
aowlfmt --stdin                # format text from stdin -> stdout  (used by aowllsp)
aowlfmt <file> --range:LO,HI   # format only lines LO..HI; print the whole result
aowlfmt <file> --range:LO,HI --write   # ...and write it back in place
```

Options: `--parser:PATH` (aowlparser binary, or `$AOWLPARSER`), `--max-blank:N`,
`--tab-width:N`, `--no-final-newline`, `--keep-leading`, `--range:LO,HI`.

### Range formatting

`--range:LO,HI` (1-based, inclusive) is the seam **aowllsp's `rangeFormatting`**
calls. It applies only the per-line transforms — trailing-whitespace strip and
(when `--tab-width` is set) leading-tab expansion — to lines in the window, and
leaves every other byte of the file exactly as it was. The whole-file concerns
(blank-run collapse, leading-blank drop, final-newline enforcement, CRLF
normalisation) are **not** applied in range mode, because an editor-local edit
must not perturb lines the caller didn't select. The **whole-file AIF gate still
runs** over the result, so a range whose reformat would change program structure
(e.g. stripping significant trailing whitespace on a line inside a triple-quoted
string) is refused and the file is left byte-identical. Without `--write` the
full resulting document is printed to stdout, so an LSP caller can diff it
against the original to compute the edit.

## Layout

| file | role |
|------|------|
| `src/aowlfmt.nim` | CLI: args, stdin, write/check modes |
| `src/rules.nim` | the whitespace/layout transforms (pure `string -> string`) |
| `src/aifgate.nim` | the aowlparser-AIF equivalence gate (the safety proof) |
| `src/format.nim` | orchestration: apply rules → verify → keep or revert |

## Build & test

```sh
bash build.sh          # -> bin/aowlfmt   (needs $HOME/aowlkit; NIMONY overrides the compiler)
bash tests/fmt.sh      # behavioural tests incl. the safety gate
bash tests/safety.sh   # zero-regression proof: 599 valid + 400 sampled Nim/tests
```

## Where it fits

Part of the aoughwl nimony tooling stack, each piece a single-purpose repo over
the shared [aowlparser](https://github.com/aoughwl/aowlparser) seam:

- **aowlparser** — Nim source → AIF (the parser everything else consumes)
- **aowlsuggest** — recovering diagnostics + verified quick-fixes
- **aowlfmt** — this: verified layout formatting
- **aowllens** — NIF/AIF lens for tooling (symbols, render, index)
- **aowllsp** — the language server, which delegates `formatting` to aowlfmt
- **aowlkit** — shared JSON / subprocess / tempfile helpers
