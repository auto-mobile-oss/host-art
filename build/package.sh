#!/usr/bin/env bash
# Packs what a run loads of the host ART build.sh made as the archive `host_test` of simee installs:
#
#   build/package.sh <work dir> <release> <out dir>
#   build/package.sh /tmp/hart art-16.0.0_r4-1 /tmp/hart/dist
#
# <out dir>/<release>-<os>-<arch>.tar.gz holds one directory, <release>/: bin/dalvikvm64, lib/, the
# boot jar framework/core-all.jar, the runtime roots under root/, and LICENSES/ with every source
# repository's license and where its source is. The same files give the same archive. Prints the
# lines a pin needs (asset, size, sha256). Refuses files that name this machine's directories. Needs
# what build.sh needs.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=$(cd "$here/../src" && pwd)
usage="usage: package.sh <work dir> <release> <out dir>"
dir=$(cd "${1:?$usage}" && pwd)
release=${2:?$usage}
mkdir -p "${3:?$usage}"
dist=$(cd "$3" && pwd)
case $(uname -s)-$(uname -m) in
  Darwin-arm64) host=macos-aarch64 ;;
  Linux-x86_64) host=linux-x86_64 ;;
  Linux-aarch64) host=linux-aarch64 ;;
  *)
    echo "package.sh: $(uname -s) $(uname -m) isn't supported" >&2
    exit 1
    ;;
esac
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
top=$tmp/$release
mkdir -p "$top"/{bin,lib,framework,root/art,root/system,LICENSES}

out=$dir/out
cp "$out/bin/dalvikvm" "$top/bin/dalvikvm64"
# The libraries, and the links ART finds them by (libart.so -> libart.dylib); no static archives.
find "$out/lib" -maxdepth 1 \( -name '*.dylib' -o -name '*.so' \) -exec cp -R {} "$top/lib/" \;
cp "$out/framework/core-all.jar" "$top/framework/"
cp -R "$out/root/i18n" "$out/root/tzdata" "$top/root/"
# The framework's natives layoutlib's library lacks (natives/natives.cpp), for tests of android.*.
[[ $host == macos-* ]] && export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-15.0} # as build.sh
java_home=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java\.home = //p')
natives=(-std=c++17 -O2 -Wno-write-strings -shared -fPIC "-ffile-prefix-map=$here/../natives/=" -I"$java_home/include")
case $host in
  macos-*) natives+=(-I"$java_home/include/darwin" -install_name @rpath/libsimee_natives.dylib -o "$top/lib/libsimee_natives.dylib") ;;
  *) natives+=(-stdlib=libc++ -static-libstdc++ -I"$java_home/include/linux" -o "$top/lib/libsimee_natives.so") ;;
esac
"${CXX:-$([[ $host == macos-* ]] && echo c++ || echo clang++-19)}" "${natives[@]}" "$here/../natives/natives.cpp"
find "$top/bin" "$top/lib" -type f | while read -r f; do
  # Local symbols go; the exported ones stay, for the frames of a stack dump. On macOS strip signs
  # the file again (ad hoc), which an arm64 Mac needs to load it.
  strip -x "$f"
done

grep -v '^\(#\|tag \|base \|$\)' "$here/sources.txt" >"$tmp/repos"
while read -r repo _; do
  # A repository's own license, or where it has none at its top, those of its parts.
  for depth in 1 5; do
    found=$(cd "$src/$repo" && find . -maxdepth "$depth" \( -type f -o -type l \) \( -name 'NOTICE*' -o -iname 'LICEN[CS]E*' -o -name COPYING \) ! -name '*.py' ! -name '*.java' | sort)
    [[ -z $found ]] || break
  done
  while read -r f; do
    [[ -z $f ]] && continue
    f=${f#./}
    cp "$src/$repo/$f" "$top/LICENSES/${repo//\//_}.${f//\//_}"
  done <<<"$found"
done <"$tmp/repos"
# The one file of build/ that isn't the simee project's: its license is the comment it starts with.
sed '/^ \*\/$/q' "$here/shims/darwin/elf.h" >"$top/LICENSES/musl.elf.h.txt"
cp "$here/../LICENSES/Apache-2.0.txt" "$top/LICENSES/simee.Apache-2.0.txt"
{
  echo "Android's runtime (ART) and core libraries for this host, built by the simee project from"
  echo "Android's sources. Not an official Android build. The complete source of these files, with the"
  echo "changes made to it and the build scripts, is"
  echo
  echo "  https://github.com/auto-mobile-oss/host-art/tree/$release"
  echo
  echo "ART is under the Apache License 2.0, most of the core libraries under the GPL 2.0 with the"
  echo "Classpath Exception; the licenses are here. A repository with no file here states the Apache"
  echo "License 2.0 in its sources; art.NOTICE has its text."
  echo
  echo "What that source was imported from, one repository and commit a line, under"
  echo "https://android.googlesource.com/platform/:"
  echo
  grep -v '^\(#\|base \|$\)' "$here/sources.txt"
} >"$top/LICENSES/README.txt"

if grep -rlF -e "$dir" -e "${here%/build}/" -e "${HOME%/}/" "$top"; then
  echo "package.sh: the files above name this machine's directories" >&2
  exit 1
fi

if [[ $host == macos-* ]]; then
  # Every file runs on the macOS the build is for.
  find "$top/bin" "$top/lib" -type f | while read -r f; do
    minos=$(vtool -show-build "$f" | awk '$1 == "minos" { print $2 }')
    if [[ $minos != "$MACOSX_DEPLOYMENT_TARGET" ]]; then
      echo "package.sh: ${f#"$top"/} is built for macOS $minos, not $MACOSX_DEPLOYMENT_TARGET" >&2
      exit 1
    fi
  done
fi

asset=$release-$host.tar.gz
python3 -I - "$tmp" "$release" "$dist/$asset" <<'PY'
import gzip, os, sys, tarfile

base, release, out = sys.argv[1:]
paths = [release]
for d, dirs, files in os.walk(os.path.join(base, release)):
    paths += [os.path.relpath(os.path.join(d, n), base) for n in dirs + files]
with open(out, "wb") as raw, gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as z:
    with tarfile.open(fileobj=z, mode="w", format=tarfile.USTAR_FORMAT) as t:
        for p in sorted(paths):
            i = t.gettarinfo(os.path.join(base, p), p)
            i.uid = i.gid = i.mtime = 0
            i.uname = i.gname = ""
            i.mode = 0o755 if i.isdir() or i.mode & 0o100 else 0o644
            if i.isreg():
                with open(os.path.join(base, p), "rb") as f:
                    t.addfile(i, f)
            else:
                t.addfile(i)
PY
echo "asset=$asset"
echo "size=$(wc -c <"$dist/$asset" | tr -d ' ')"
echo "sha256=$(shasum -a 256 "$dist/$asset" | cut -d' ' -f1)"
