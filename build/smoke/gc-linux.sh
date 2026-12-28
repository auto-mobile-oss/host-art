#!/usr/bin/env bash
# Makes the garbage collector compact on Linux and says how: which collector ran and whether it moved
# pages with UFFDIO_MOVE (a kernel from 6.8) or copied them. On a kernel from 6.8 the run fails when
# MOVE wasn't used. Run it beside smoke.sh, with the same arguments:
#
#   build/smoke/gc-linux.sh <work dir> [runtime]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dir=$(cd "${1:?usage: gc-linux.sh <work dir> [runtime]}" && pwd)
art=$(cd "${2:-$dir/out}" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
javac --release 17 -nowarn -d "$tmp" "$here/GcStress.java"
java -cp "$dir/r8-9.6.3.jar" com.android.tools.r8.D8 --min-api 36 --output "$tmp" "$tmp"/GcStress*.class
"${CC:-clang-19}" -shared -fPIC -O1 -o "$tmp/uffd_count.so" "$here/uffd_count.c" -ldl
LD_PRELOAD="$tmp/uffd_count.so" "$here/../run.sh" "$art" -verbose:gc -Xmx256m -cp "$tmp/classes.dex" GcStress >"$tmp/out" 2>"$tmp/err" || {
  tail -50 "$tmp/err" >&2
  exit 1
}
grep -q '^gc stress ok ' "$tmp/out" || { echo "gc-linux.sh: GcStress didn't finish: $(cat "$tmp/out")" >&2; exit 1; }
kernel=$(uname -r)
collector=$(grep -o 'Explicit [a-z ]*GC' "$tmp/err" | sort -u | head -1)
count=$(grep -c ' GC freed ' "$tmp/err" || true)
counts=$(grep '^uffd ioctls:' "$tmp/err")
echo "kernel $kernel; $count collections, the explicit ones '${collector#Explicit }'; $counts"
[[ $collector == *"concurrent mark compact"* ]] || { echo "gc-linux.sh: the collector wasn't the concurrent mark compact one" >&2; exit 1; }
if [[ $(printf '%s\n6.8\n' "$kernel" | sort -V | head -1) == 6.8 ]]; then
  grep -Eq 'MOVE ok=[1-9]' <<<"$counts" || { echo "gc-linux.sh: kernel $kernel has UFFDIO_MOVE but the collector didn't use it" >&2; exit 1; }
  echo "UFFDIO_MOVE was used"
else
  grep -Eq 'COPY ok=[1-9]' <<<"$counts" || { echo "gc-linux.sh: the collector neither moved nor copied pages" >&2; exit 1; }
  echo "kernel $kernel has no UFFDIO_MOVE: pages were copied"
fi
