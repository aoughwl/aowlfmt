#!/usr/bin/env bash
# Build aowlfmt with the Nimony compiler. Like aowlsuggest, aowlfmt consumes
# aowlparser purely as a subprocess (no -p: include of aowlparser is needed);
# it only links its own stdlib plus the shared aowlkit helpers.
#
# The nimony toolchain serializes native codegen through one shared build lock,
# so we flock before invoking the compiler. Override the compiler with
# NIMONY=/path/to/nimony and aowlkit with AOWLKIT=/path/to/aowlkit/src.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NIMONY="${NIMONY:-$HOME/nimony/bin/nimony}"
AOWLKIT="${AOWLKIT:-$HOME/aowlkit/src}"
LOCK="${NIMONY_BUILD_LOCK:-$HOME/.nimony-build.lock}"
cd "$ROOT"

build() {
  "$NIMONY" c --base:src -p:"$AOWLKIT" -d:nimony src/aowlfmt.nim 2>&1
}

run_locked() {
  if command -v flock >/dev/null 2>&1; then
    exec 9>"$LOCK"
    flock 9
  fi
  build
}

log="$(run_locked)"; rc=$?
if [ $rc -ne 0 ] || grep -qE '(^|[^a-zA-Z])Error:' <<<"$log"; then
  echo "$log" | grep -E 'Error:' | head -20
  echo "BUILD-FAIL"
  echo "BUILD-DONE"
  exit 1
fi

mkdir -p bin
exe="$(find nimcache -type f -name aowlfmt -executable -printf '%T@ %p\n' 2>/dev/null \
       | sort -rn | head -1 | cut -d' ' -f2-)"
if [ -z "${exe:-}" ]; then
  echo "build.sh: could not locate built aowlfmt in nimcache/" >&2
  echo "BUILD-FAIL"; echo "BUILD-DONE"
  exit 1
fi
cp "$exe" bin/aowlfmt
echo "built bin/aowlfmt"
echo "BUILD-OK"
echo "BUILD-DONE"
