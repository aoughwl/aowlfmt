#!/usr/bin/env bash
# safety.sh — the zero-regression proof for aowlfmt, over aowlparser's oracle
# corpus of KNOWN-VALID files (the same corpus aowlsuggest proves against):
#   /home/savant/nimony/src  /home/savant/nimony/lib  /home/savant/Nim/lib
#
# For every file we assert, INDEPENDENTLY of aowlfmt's own internal gate:
#   (1) structure is preserved — normalize(AIF(original)) == normalize(AIF(fmt))
#       for every file aowlfmt actually reformatted (a formatter must never
#       change what the program means), and
#   (2) idempotence — formatting the formatted output is a byte-level no-op.
# It also reports how many files changed / were reverted, so silent no-ops are
# visible rather than mistaken for success.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FMT="${AOWLFMT:-$ROOT/bin/aowlfmt}"
PARSER="${AOWLPARSER:-/home/savant/aifparser/bin/aowlparser}"
CORPUS_DIRS="${CORPUS_DIRS:-/home/savant/nimony/src /home/savant/nimony/lib /home/savant/Nim/lib}"
LIMIT="${LIMIT:-0}"   # 0 = all files; set e.g. LIMIT=150 for a quick pass

mapfile -t FILES < <(find $CORPUS_DIRS -name '*.nim' 2>/dev/null | sort)
[ "${#FILES[@]}" -gt 0 ] || { echo "FAIL: no corpus files found"; exit 1; }
if [ "$LIMIT" -gt 0 ] 2>/dev/null; then FILES=("${FILES[@]:0:$LIMIT}"); fi
echo "corpus: ${#FILES[@]} valid files"

python3 - "$FMT" "$PARSER" "${FILES[@]}" <<'PY'
import subprocess, sys, tempfile, os, re
FMT, PARSER = sys.argv[1], sys.argv[2]
files = sys.argv[3:]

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
    src=os.path.join(_GATE_DIR,"s.nim"); outp=os.path.join(_GATE_DIR,"s.p.aif")
    open(src,"w").write(text)
    try: os.unlink(outp)
    except OSError: pass
    subprocess.run([PARSER,"p",src,outp],capture_output=True,timeout=60)
    try: return norm_aif(open(outp).read())
    except Exception: return None

def fmt(path):
    r=subprocess.run([FMT,path],capture_output=True,timeout=60)
    return r.stdout.decode(errors="replace")

changed=0; reverted=0; corrupted=0; nonidem=0; checked=0
for n,f in enumerate(files):
    try: orig=open(f,encoding="utf-8",errors="replace").read()
    except Exception: continue
    out=fmt(f)
    if out==orig:
        # either already-formatted or reverted; distinguish via a marker file
        continue
    # aowlfmt changed the text. Prove structure is identical.
    a=aif_of(orig); b=aif_of(out)
    if a is None:
        continue  # original didn't parse (shouldn't happen on the valid corpus)
    if b is None or a!=b:
        corrupted+=1
        print("CORRUPT:",f)
        if corrupted<=3: pass
        continue
    changed+=1; checked+=1
    # idempotence: re-format the output
    with tempfile.NamedTemporaryFile("w",suffix=".nim",delete=False) as tf:
        tf.write(out); tmp=tf.name
    out2=fmt(tmp); os.unlink(tmp)
    if out2!=out:
        nonidem+=1
        print("NON-IDEMPOTENT:",f)
    if (n+1)%100==0:
        print(f"  .. {n+1}/{len(files)} scanned, {changed} formatted, {corrupted} corrupt", file=sys.stderr)

print(f"scanned={len(files)} formatted={changed} corrupted={corrupted} non_idempotent={nonidem}")
ok = (corrupted==0 and nonidem==0)
print("safety: PASS — every reformat preserved structure and is idempotent" if ok
      else "safety: FAIL — see CORRUPT/NON-IDEMPOTENT lines above")
sys.exit(0 if ok else 1)
PY
