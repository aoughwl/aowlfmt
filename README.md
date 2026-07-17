# aowlfmt

A **verified layout formatter** for Nim / aowl source, written in Nimony.

aowlfmt normalises whitespace and layout — trailing spaces, runs of blank lines,
the final newline, optional tab→space indentation — and then **proves it changed
nothing but layout** before it will touch your file. It never reimplements the
lexer or parser: that is [aowlparser](https://github.com/aoughwl/aowlparser)'s
job. aowlfmt consumes aowlparser across one seam and uses it as an oracle.

> Status: **safe and shipping.** Proven over the 599-file valid corpus (the
> nimony compiler + nimony stdlib + the full upstream Nim stdlib): every
> reformat preserved program structure and is idempotent; **0 corrupted, 0
> non-idempotent.**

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

Token-level spacing (around operators, after commas) is deliberately *not* here
yet: doing it safely needs aowlparser to expose its token stream, so aowlfmt
never has to guess where strings and comments begin. That's the next seam.

## Usage

```sh
aowlfmt <file>...              # print the formatted text to stdout
aowlfmt <file>... --write      # rewrite each file in place (only if changed & safe)
aowlfmt <file>... --check      # exit 1 if any file is not already formatted
aowlfmt --stdin                # format text from stdin -> stdout  (used by aowllsp)
```

Options: `--parser:PATH` (aowlparser binary, or `$AOWLPARSER`), `--max-blank:N`,
`--tab-width:N`, `--no-final-newline`, `--keep-leading`.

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
bash tests/safety.sh   # zero-regression proof over the 599-file valid corpus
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
