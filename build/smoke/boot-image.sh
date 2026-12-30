#!/usr/bin/env bash
# The compiler makes a boot image of the core library, and a run starts from it: with the same answers, and
# from the image (not silently without it). Prints how long the image takes to make and how long a start takes
# with and without it.
#
#   build/smoke/boot-image.sh <work dir> [runtime]
#
# The runtime is <work dir>/out, or the one named: a directory package.sh's archive unpacks to. smoke.sh runs
# this at its end. With SMOKE_DEX set to a classes.dex of Hello.java and Started.java, that is run and nothing
# is compiled (<work dir> then only has to exist): for a machine with no JDK, such as the one that unpacks the
# archive. It needs `zip`.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dir=$(cd "${1:?usage: boot-image.sh <work dir> [runtime]}" && pwd)
art=$(cd "${2:-$dir/out}" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [[ -n ${SMOKE_DEX:-} ]]; then
  cp "$SMOKE_DEX" "$tmp/classes.dex"
else
  javac --release 17 -nowarn -d "$tmp" "$here/Hello.java" "$here/Started.java"
  java -cp "$dir/r8-9.6.3.jar" com.android.tools.r8.D8 --min-api 36 --output "$tmp" "$tmp"/*.class
fi
case $(uname -m) in
  arm64 | aarch64) isa=arm64 ;;
  *) isa=$(uname -m) ;;
esac
now() { python3 -I -c 'import time; print(time.monotonic())'; }
seconds() { python3 -I -c 'import sys; print("%.1f" % (float(sys.argv[2]) - float(sys.argv[1])))' "$1" "$2"; }

"$here/../run.sh" "$art" -cp "$tmp/classes.dex" Hello >"$tmp/got" 2>"$tmp/err" || {
  tail -50 "$tmp/err" >&2
  exit 1
}
mkdir -p "$tmp/image/$isa" "$tmp/data"
jar=$art/framework/core-all.jar
root=$art/root
dex2oat() {
  ANDROID_DATA=$tmp/data ANDROID_ROOT=$root/system ANDROID_I18N_ROOT=$root/i18n ANDROID_ART_ROOT=$root/art ANDROID_TZDATA_ROOT=$root/tzdata \
    "$art/bin/dex2oat" --runtime-arg -Xms64m --runtime-arg -Xmx1024m --runtime-arg "-Xbootclasspath:$jar" \
    --runtime-arg "-Xbootclasspath-locations:$jar" "--instruction-set=$isa" --no-watch-dog "--android-root=$root/system" "$@"
}
began=$(now)
dex2oat "--dex-file=$jar" "--dex-location=$jar" "--image=$tmp/image/$isa/boot.art" \
  "--oat-file=$tmp/image/$isa/boot.oat" "--oat-location=$tmp/image/boot.oat" --base=0x60000000 --compiler-filter=speed 2>"$tmp/err" || {
  tail -50 "$tmp/err" >&2
  exit 1
}
made=$(seconds "$began" "$(now)")
for f in boot.art boot.oat boot.vdex; do
  [[ -s $tmp/image/$isa/$f ]] || {
    echo "boot-image.sh: dex2oat made no $f" >&2
    exit 1
  }
done
from_image() { "$here/../run.sh" "$art" -Xnorelocate "-Ximage:$tmp/image/$1" -verbose:image -cp "$tmp/classes.dex" Hello >"$tmp/imaged" 2>"$tmp/err"; }
began=$(now)
if ! from_image boot.art || grep -q 'Could not create image space' "$tmp/err" || ! grep -q 'LoadFromSystem' "$tmp/err" "$tmp/imaged"; then
  tail -50 "$tmp/err" >&2
  echo "boot-image.sh: no run from a boot image" >&2
  exit 1
fi
with=$(seconds "$began" "$(now)")
# The first line has the time it took.
if [[ $(grep -E ' ok$' "$tmp/imaged") != "$(grep -E ' ok$' "$tmp/got")" ]]; then
  diff "$tmp/got" "$tmp/imaged" >&2 || true
  echo "boot-image.sh: a run from a boot image answers otherwise" >&2
  exit 1
fi
began=$(now)
"$here/../run.sh" "$art" -cp "$tmp/classes.dex" Hello >/dev/null 2>&1
without=$(seconds "$began" "$(now)")
# An app that says its start is over goes on. ART thinks of a snapshot of its classes only if it knows them for checked:
# what `dex2oat` found about them is beside the app.
(cd "$tmp" && zip -q -0 started.jar classes.dex)
dex2oat --runtime-arg -Xnorelocate "--boot-image=$tmp/image/boot.art" "--dex-file=$tmp/started.jar" "--dex-location=$tmp/started.jar" \
  "--oat-file=$tmp/started.odex" "--output-vdex=$tmp/primary.vdex" --compiler-filter=verify --copy-dex-files=false 2>"$tmp/err" || {
  tail -50 "$tmp/err" >&2
  exit 1
}
(cd "$tmp" && zip -q -0 started.dm primary.vdex)
# ART may write an app image of the classes it knows, to a path beside where it runs.
if ! (cd "$tmp" && "$here/../run.sh" "$art" -Xnorelocate "-Ximage:$tmp/image/boot.art" -cp "$tmp/started.jar" Started) >"$tmp/started" 2>"$tmp/err" ||
  ! grep -q '^started ok$' "$tmp/started"; then
  tail -50 "$tmp/err" >&2
  echo "boot-image.sh: a run from a boot image ends when its start is over" >&2
  exit 1
fi
# Without its files, a run starts as before.
if ! from_image missing.art || ! grep -q '^hello ' "$tmp/imaged" || grep -q 'LoadFromSystem' "$tmp/err" "$tmp/imaged"; then
  echo "boot-image.sh: a run whose boot image is missing doesn't start" >&2
  exit 1
fi
echo "boot image ok (made in $made s; Hello runs in $with s from it, $without s without it)"
