#!/usr/bin/env bash
# fmt.sh — behavioural tests for aowlfmt: the layout rules, idempotence, check
# mode, stdin, and — most importantly — the AIF safety gate that refuses any
# reformatting which would change what the program means.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FMT="${AOWLFMT:-$ROOT/bin/aowlfmt}"
[ -x "$FMT" ] || { echo "building aowlfmt ..."; bash "$ROOT/build.sh" >/dev/null || { echo "build failed"; exit 1; }; }
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
fail=0

# --- basic layout normalisation --------------------------------------------
# trailing whitespace, a 3-blank run collapsed to 1, and a missing final NL.
printf 'let a = 1   \n\n\n\nlet b = 2' > "$WORK/a.nim"
got="$("$FMT" "$WORK/a.nim")"
want="$(printf 'let a = 1\n\nlet b = 2\n')"
[ "$got" = "$want" ] || { echo "FAIL: basic layout, got $(printf '%q' "$got")"; fail=1; }

# --- leading blank lines dropped -------------------------------------------
printf '\n\nlet x = 1\n' > "$WORK/lead.nim"
[ "$("$FMT" "$WORK/lead.nim")" = "let x = 1" ] || { echo "FAIL: leading blanks not dropped"; fail=1; }

# --- idempotence: formatting the output is a no-op --------------------------
"$FMT" "$WORK/a.nim" > "$WORK/a1.nim"
"$FMT" "$WORK/a1.nim" > "$WORK/a2.nim"
diff -q "$WORK/a1.nim" "$WORK/a2.nim" >/dev/null || { echo "FAIL: not idempotent"; fail=1; }

# --- --check exit codes -----------------------------------------------------
"$FMT" --check "$WORK/a.nim" >/dev/null 2>&1 && { echo "FAIL: --check should be 1 on unformatted"; fail=1; }
"$FMT" --check "$WORK/a1.nim" >/dev/null 2>&1 || { echo "FAIL: --check should be 0 on formatted"; fail=1; }

# --- --write only rewrites when it changed & is safe -----------------------
cp "$WORK/a.nim" "$WORK/w.nim"
"$FMT" --write "$WORK/w.nim" >/dev/null 2>&1
diff -q "$WORK/w.nim" "$WORK/a1.nim" >/dev/null || { echo "FAIL: --write did not format"; fail=1; }

# --- stdin -> stdout --------------------------------------------------------
got="$(printf 'let a = 1   \n' | "$FMT" --stdin)"
[ "$got" = "$(printf 'let a = 1\n')" ] || { echo "FAIL: --stdin"; fail=1; }

# --- THE SAFETY GATE: significant trailing ws inside a triple-quoted string
# must NOT be stripped; the gate detects the structural change and reverts.
printf 'let s = """\nkeep me   \n"""\n\n\n\necho s   \n' > "$WORK/danger.nim"
cp "$WORK/danger.nim" "$WORK/danger.orig"
"$FMT" --write "$WORK/danger.nim" >/dev/null 2>&1
diff -q "$WORK/danger.nim" "$WORK/danger.orig" >/dev/null || {
  echo "FAIL: gate let a semantic-changing format through!"; fail=1; }
# and stdout mode reports it as unchanged on stderr
"$FMT" "$WORK/danger.orig" 2>"$WORK/err" >/dev/null
grep -q 'structure changed' "$WORK/err" || { echo "FAIL: gate did not report structure change"; fail=1; }

# --- unparseable input is left alone ---------------------------------------
printf 'proc (((\n' > "$WORK/bad.nim"
cp "$WORK/bad.nim" "$WORK/bad.orig"
"$FMT" --write "$WORK/bad.nim" >/dev/null 2>&1
diff -q "$WORK/bad.nim" "$WORK/bad.orig" >/dev/null || { echo "FAIL: unparseable file altered"; fail=1; }

# --- tab-width converts leading indentation (gate-verified) ----------------
printf 'if true:\n\techo 1\n' > "$WORK/tab.nim"
got="$("$FMT" --tab-width:2 "$WORK/tab.nim")"
[ "$got" = "$(printf 'if true:\n  echo 1\n')" ] || { echo "FAIL: tab-width conversion, got $(printf '%q' "$got")"; fail=1; }

# --- RANGE MODE: format only the selected lines -----------------------------
# line 1 has trailing ws (in range), line 3 has trailing ws (out of range).
# Only line 1 is stripped; line 3's trailing ws is left byte-identical; blank
# runs / leading blanks / final newline are NOT touched in range mode.
printf 'let a = 1   \nlet b = 2\nlet c = 3   \n' > "$WORK/rg.nim"
got="$("$FMT" --range:1,1 "$WORK/rg.nim")"
want="$(printf 'let a = 1\nlet b = 2\nlet c = 3   \n')"
[ "$got" = "$want" ] || { echo "FAIL: range 1,1 got $(printf '%q' "$got")"; fail=1; }

# range idempotence: formatting the range twice == once
"$FMT" --range:1,1 "$WORK/rg.nim" > "$WORK/rg1.nim"
"$FMT" --range:1,1 "$WORK/rg1.nim" > "$WORK/rg2.nim"
diff -q "$WORK/rg1.nim" "$WORK/rg2.nim" >/dev/null || { echo "FAIL: range not idempotent"; fail=1; }

# range mode does NOT collapse blank runs or drop leading/trailing blanks:
# a 3-blank run untouched, leading blank kept, only the selected line stripped.
printf '\nlet a = 1   \n\n\n\nlet b = 2\n' > "$WORK/rgb.nim"
got="$("$FMT" --range:2,2 "$WORK/rgb.nim")"
want="$(printf '\nlet a = 1\n\n\n\nlet b = 2\n')"
[ "$got" = "$want" ] || { echo "FAIL: range must not touch blanks, got $(printf '%q' "$got")"; fail=1; }

# range --write rewrites in place, only the selected line
cp "$WORK/rg.nim" "$WORK/rgw.nim"
"$FMT" --range:1,1 --write "$WORK/rgw.nim" >/dev/null 2>&1
diff -q "$WORK/rgw.nim" "$WORK/rg1.nim" >/dev/null || { echo "FAIL: range --write mismatch"; fail=1; }

# range that would change structure (trailing ws inside a triple-quoted string)
# must be REFUSED by the gate -> the file is left byte-identical.
printf 'let s = """\nkeep me   \n"""\necho s\n' > "$WORK/rgs.nim"
cp "$WORK/rgs.nim" "$WORK/rgs.orig"
"$FMT" --range:2,2 --write "$WORK/rgs.nim" 2>"$WORK/rgerr" >/dev/null
diff -q "$WORK/rgs.nim" "$WORK/rgs.orig" >/dev/null || {
  echo "FAIL: range gate let a structure-changing format through!"; fail=1; }
grep -q 'structure changed' "$WORK/rgerr" || { echo "FAIL: range gate did not report structure change"; fail=1; }

if [ "$fail" -eq 0 ]; then echo "fmt: all checks passed"; else echo "fmt: FAILURES above"; fi
exit "$fail"
