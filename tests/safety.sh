#!/usr/bin/env bash
# safety.sh — the zero-regression proof for aowlfmt, over aowlparser's oracle
# corpus of KNOWN-VALID files (the same corpus aowlsuggest proves against):
#   /home/savant/nimony/src  /home/savant/nimony/lib  /home/savant/Nim/lib
#
# ...PLUS a stratified sample (default 400) of the ~2890 files under
#   /home/savant/Nim/tests
# which are intentionally weird — but valid — Nim programs. aowlparser cannot
# parse a handful of them (deliberately malformed negative tests, exotic syntax);
# by design aowlfmt leaves any file it cannot get an AIF for untouched, so we
# COUNT those skips and do not fail on them.
#
# For every file aowlfmt actually reformats we assert, INDEPENDENTLY of aowlfmt's
# own internal gate:
#   (1) structure is preserved — normalize(AIF(original)) == normalize(AIF(fmt))
#       (a formatter must never change what the program means), and
#   (2) idempotence — formatting the formatted output is a byte-level no-op.
# It also reports how many files changed / were skipped, so silent no-ops are
# visible rather than mistaken for success.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FMT="${AOWLFMT:-$ROOT/bin/aowlfmt}"
PARSER="${AOWLPARSER:-/home/savant/aifparser/bin/aowlparser}"
CORPUS_DIRS="${CORPUS_DIRS:-/home/savant/nimony/src /home/savant/nimony/lib /home/savant/Nim/lib}"
TESTS_DIR="${TESTS_DIR:-/home/savant/Nim/tests}"
LIMIT="${LIMIT:-0}"            # 0 = all valid-corpus files; e.g. LIMIT=150 = quick
TESTS_LIMIT="${TESTS_LIMIT:-400}"  # size of the Nim/tests sample (0 = skip)

mapfile -t FILES < <(find $CORPUS_DIRS -name '*.nim' 2>/dev/null | sort)
[ "${#FILES[@]}" -gt 0 ] || { echo "FAIL: no corpus files found"; exit 1; }
if [ "$LIMIT" -gt 0 ] 2>/dev/null; then FILES=("${FILES[@]:0:$LIMIT}"); fi
VALID_COUNT="${#FILES[@]}"

# Stratified sample of the Nim/tests tree: sort, then take an even stride so the
# sample spreads across the whole directory tree rather than clustering in the
# alphabetically-first subdirs.
TESTS_COUNT=0
if [ "$TESTS_LIMIT" -gt 0 ] 2>/dev/null && [ -d "$TESTS_DIR" ]; then
  mapfile -t ALLTESTS < <(find "$TESTS_DIR" -name '*.nim' 2>/dev/null | sort)
  total="${#ALLTESTS[@]}"
  if [ "$total" -gt 0 ]; then
    if [ "$total" -le "$TESTS_LIMIT" ]; then
      SAMPLE=("${ALLTESTS[@]}")
    else
      stride=$(( total / TESTS_LIMIT ))
      [ "$stride" -lt 1 ] && stride=1
      SAMPLE=()
      idx=0
      while [ "$idx" -lt "$total" ] && [ "${#SAMPLE[@]}" -lt "$TESTS_LIMIT" ]; do
        SAMPLE+=("${ALLTESTS[$idx]}")
        idx=$(( idx + stride ))
      done
    fi
    TESTS_COUNT="${#SAMPLE[@]}"
    FILES+=("${SAMPLE[@]}")
  fi
fi

echo "corpus: ${VALID_COUNT} known-valid files + ${TESTS_COUNT} sampled from ${TESTS_DIR} = ${#FILES[@]} total"

python3 - "$FMT" "$PARSER" "$VALID_COUNT" "${FILES[@]}" <<'PY'
import subprocess, sys, tempfile, os, re
FMT, PARSER = sys.argv[1], sys.argv[2]
valid_count = int(sys.argv[3])
files = sys.argv[4:]

INFO = re.compile(r'[@~][0-9A-Fa-f,+\-]*')
def norm_aif(aif):
    # strip position-info suffixes outside strings + collapse whitespace,
    # mirroring aowlfmt's own aifgate.normalizeAif (independent reimplementation).
    out=[]; i=0; instr=False
    while i < len(aif):
        c=aif[i]
        if instr:
            out.append(c)
            if c=='\\' and i+1<len(aif): out.append(aif[i+1]); i+=2; continue
            if c=='"': instr=False
            i+=1; continue
        if c=='"': instr=True; out.append(c); i+=1; continue
        if c in '@~':
            i+=1
            while i<len(aif) and (aif[i] in '0123456789abcdefABCDEF,+-'): i+=1
            continue
        out.append(c); i+=1
    return re.sub(r'\s+',' ',''.join(out)).strip()

_GATE_DIR = tempfile.mkdtemp()
def aif_of(text):
    # Use ONE fixed path for every parse (as aowlfmt's gate does) so the AIF's
    # source-path token is identical across calls and cancels in comparison.
    # A per-call random tempdir would make the path token differ -> false CORRUPT.
    # latin-1 everywhere: a bijection byte<->codepoint that round-trips all 256
    # byte values exactly and never raises — the AIF legitimately contains raw
    # non-UTF-8 bytes (e.g. 0x80 from some string/char literals), and a strict
    # utf-8 read here would spuriously fail and look like corruption.
    src=os.path.join(_GATE_DIR,"s.nim"); outp=os.path.join(_GATE_DIR,"s.p.aif")
    open(src,"w",encoding="latin-1").write(text)
    try: os.unlink(outp)
    except OSError: pass
    subprocess.run([PARSER,"p",src,outp],capture_output=True,timeout=60)
    try: return norm_aif(open(outp,encoding="latin-1").read())
    except Exception: return None

def fmt(path):
    r=subprocess.run([FMT,path],capture_output=True,timeout=60)
    return r.stdout.decode("latin-1")

changed=0; corrupted=0; nonidem=0; unparseable=0; checked=0
for n,f in enumerate(files):
    try: orig=open(f,encoding="latin-1").read()
    except Exception: continue
    out=fmt(f)
    if out==orig:
        # either already-formatted, reverted, or (for a file aowlparser can't
        # parse) left untouched by design. Distinguish the last case so the
        # unparseable count is honest rather than hidden in the no-op bucket.
        if aif_of(orig) is None: unparseable+=1
        continue
    # aowlfmt changed the text. Prove structure is identical.
    a=aif_of(orig); b=aif_of(out)
    if a is None:
        # Original doesn't parse yet aowlfmt still changed it? That would be a
        # gate escape (aowlfmt must never reformat an unparseable file).
        corrupted+=1; print("CORRUPT(unparseable-but-changed):",f); continue
    if b is None or a!=b:
        corrupted+=1
        print("CORRUPT:",f)
        continue
    changed+=1; checked+=1
    # idempotence: re-format the output
    with tempfile.NamedTemporaryFile("w",suffix=".nim",delete=False,encoding="latin-1") as tf:
        tf.write(out); tmp=tf.name
    out2=fmt(tmp); os.unlink(tmp)
    if out2!=out:
        nonidem+=1
        print("NON-IDEMPOTENT:",f)
    if (n+1)%200==0:
        print(f"  .. {n+1}/{len(files)} scanned, {changed} formatted, "
              f"{unparseable} unparseable(skipped), {corrupted} corrupt", file=sys.stderr)

print(f"scanned={len(files)} formatted={changed} unparseable_skipped={unparseable} "
      f"corrupted={corrupted} non_idempotent={nonidem}")
ok = (corrupted==0 and nonidem==0)
print("safety: PASS — every reformat preserved structure and is idempotent "
      "(unparseable files left untouched by design)" if ok
      else "safety: FAIL — see CORRUPT/NON-IDEMPOTENT lines above")
sys.exit(0 if ok else 1)
PY
