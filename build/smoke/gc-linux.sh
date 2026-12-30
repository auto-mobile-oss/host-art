#!/usr/bin/env bash
# Makes the garbage collector compact on Linux and says how: which collector ran and whether it moved
# pages with UFFDIO_MOVE or copied them. ART on a host uses MOVE only on a kernel that has the fixes of
# its bugs, 6.12.20, 6.13.8 or 6.14 and later (safe_to_use_move in gc/collector/mark_compact.cc), so on
# an older one the run fails when it moved pages, and on those when it copied them. Run it beside
# smoke.sh, with the same arguments:
#
#   build/smoke/gc-linux.sh <work dir> [runtime]
#
# With GC_STRESS_DEX set to a classes.dex of GcStress.java, that is run and nothing is compiled (<work
# dir> then only has to exist): for a machine with no JDK, such as the one that unpacks the archive. Without
# it, a second program (straddle.py) runs with userfaultfd refused, as a sandbox may, where the collector
# stops everything to compact and must not use userfaultfd (auto-mobile-oss/simee#6241).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dir=$(cd "${1:?usage: gc-linux.sh <work dir> [runtime]}" && pwd)
art=$(cd "${2:-$dir/out}" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [[ -n ${GC_STRESS_DEX:-} ]]; then
  cp "$GC_STRESS_DEX" "$tmp/classes.dex"
else
  javac --release 17 -nowarn -d "$tmp" "$here/GcStress.java"
  java -cp "$dir/r8-9.6.3.jar" com.android.tools.r8.D8 --min-api 36 --output "$tmp" "$tmp"/GcStress*.class
fi
"${CC:-clang-19}" -shared -fPIC -O1 -o "$tmp/uffd_count.so" "$here/uffd_count.c" -ldl
LD_PRELOAD="$tmp/uffd_count.so" "$here/../run.sh" "$art" -verbose:gc -Xmx256m -cp "$tmp/classes.dex" GcStress >"$tmp/out" 2>"$tmp/err" || {
  tail -50 "$tmp/err" >&2
  exit 1
}
grep -q '^gc stress ok ' "$tmp/out" || { echo "gc-linux.sh: GcStress didn't finish: $(cat "$tmp/out")" >&2; exit 1; }
kernel=$(uname -r)
collector=$(grep -o 'Explicit [a-z ]*GC' "$tmp/err" | sort -u | sed -n 1p)
count=$(grep -c ' GC freed ' "$tmp/err" || true)
counts=$(grep '^uffd ioctls:' "$tmp/err")
echo "kernel $kernel; $count collections, the explicit ones '${collector#Explicit }'; $counts"
[[ $collector == *"concurrent mark compact"* ]] || { echo "gc-linux.sh: the collector wasn't the concurrent mark compact one" >&2; exit 1; }
IFS=. read -r major minor lts _ <<<"${kernel%%[-+ ]*}"
if ((major > 6 || (major == 6 && (minor > 13 || (minor == 13 && lts > 7) || (minor == 12 && lts > 19))))); then
  grep -Eq 'MOVE ok=[1-9]' <<<"$counts" || { echo "gc-linux.sh: kernel $kernel is one ART uses UFFDIO_MOVE on, and the collector didn't" >&2; exit 1; }
  echo "UFFDIO_MOVE was used"
else
  grep -Eq 'MOVE ok=0 failed=0, COPY ok=[1-9]' <<<"$counts" || { echo "gc-linux.sh: kernel $kernel is one ART copies pages on, and it didn't ($counts)" >&2; exit 1; }
  echo "kernel $kernel is one ART copies pages on (before 6.12.20)"
fi

[[ -z ${GC_STRESS_DEX:-} ]] || exit 0
mkdir "$tmp/straddle"
python3 -I "$here/straddle.py" 1500 "$tmp/straddle/Straddle.java"
javac --release 17 -nowarn -d "$tmp/straddle/classes" "$tmp/straddle/Straddle.java"
java -cp "$dir/r8-9.6.3.jar" com.android.tools.r8.D8 --min-api 36 --output "$tmp/straddle" "$tmp"/straddle/classes/*.class
for refuse in "" 1; do
  env ${refuse:+UFFD_REFUSE=1} LD_PRELOAD="$tmp/uffd_count.so" "$here/../run.sh" "$art" -verbose:gc -Xmx128m \
    -cp "$tmp/straddle/classes.dex" Straddle 6 >"$tmp/out" 2>"$tmp/err" && grep -q '^all kept$' "$tmp/out" || {
    tail -50 "$tmp/err" >&2
    echo "gc-linux.sh: Straddle failed, UFFD_REFUSE='$refuse'" >&2
    exit 1
  }
done
grep -q 'falling back to stop-the-world compaction' "$tmp/err" || { echo "gc-linux.sh: the collector didn't fall back without userfaultfd" >&2; exit 1; }
! grep '^uffd ioctls:' "$tmp/err" >&2 || { echo "gc-linux.sh: the collector used userfaultfd where there is none" >&2; exit 1; }
echo "with userfaultfd refused, $(grep -c ' GC freed ' "$tmp/err") collections kept every object"
