# Host ART from source, without Soong

Builds Android's runtime (`dalvikvm`, `libart`, libcore's natives) for the host from the sources in
`../src`, for macOS, which Android no longer builds it for, and for Linux. Why and how:
[simee's research notes](https://github.com/auto-mobile-oss/simee/blob/main/docs/research/host-art.md),
section 10.

- `sources.txt`: the Android tag and the commit each directory of `src/` was imported from.
- `bp.py`: reads Android.bp (assignments, `+`, `select()` with bound patterns, `build = [...]`)
  and resolves a module for a host: defaults, `target`, `arch`, `multilib` and ART's `codegen`.
- `gen.py`: walks the targets' dependency closure and writes `build.ninja`, running genrules
  itself (operator_out sources, mterp, `asm_defines.h`, aconfig flag headers, which read false).
- `overrides.json`: what Soong decides in Go (global flags, ART's `art.go` flags, codegen arches),
  modules taken from the system (libcap on Linux), dropped, or extended.
- `java.py`: builds the boot jar, `core-all.jar` (core-oj, core-libart, okhttp, ICU4J, conscrypt,
  Bouncy Castle and Apache XML in one dex jar), the way Soong compiles core-all: javac with
  `--patch-module java.base`, then D8 (R8 9.6.3, sha256-checked: the tag's own D8 can't read
  Java 21 class files). aconfig flags compile as `Flags` classes that read false, like the C
  headers. On macOS, `OsConstants` gets that system's numbers instead of Linux's. Lays out the
  runtime root (`out/root`: ICU's data and the time zone files).
- `shims/`: headers for what this build leaves out (Rust demangling, `<stdatomic.h>` for C++).
- `build.sh <dir>`: generate, ninja, the boot jar. `run.sh <dir>/out [args]` runs dalvikvm with it;
  `smoke/smoke.sh <dir>` compiles `smoke/Hello.java` and `smoke/Hot.java` and checks what they print,
  the second one interpreted and compiled. Then `smoke/boot-image.sh` has `dex2oat` make a boot image of
  the core library, starts from it, and checks that the image was used (`-verbose:image` says it loaded
  one, and doesn't for a missing one).
- `package.sh <dir> <release> <out dir>`: packs what a run loads as the archive simee installs, the
  same archive for the same files, with the licenses and none of the build machine's paths.

The heap window (`-DART_HEAP_WINDOW=1`, on for darwin): ART
keeps heap references as 32 bits and maps the heap below 4 GB, which macOS arm64 reserves
(`__PAGEZERO`; a smaller one gets the binary killed). With the window, MemMap picks a free 4
GB-aligned 4 GB range at start, "low 4 GB" maps land in it, and a reference is the offset into
it (truncate to compress, OR the base back to decompress; `reinterpret_cast32` and
`PtrCompression` in `casts.h`). On Linux, `HOST_ART_CFLAGS=-DART_HEAP_WINDOW=1` builds the same:
Hello and simee's `scripts/host-art/framework-smoke.sh` give the same results as without it (19 of 20 calls), the heap above
4 GB.

Boot images: the archive has `bin/dex2oat`, ART's compiler, and no image. simee makes one on the
user's own machine, for the framework it runs, and passes it with `-Xnorelocate -Ximage:`. An image's
addresses are offsets into the heap window, like every reference; `--base` is such an offset. Native methods
in an image go through ART's generic trampoline, and ART's own ELF loader maps the `.oat` file, which macOS's
`dlopen` can't. The compiler is under the Apache License 2.0 like the rest of ART, and is linked from
repositories whose licenses the archive has already. On Linux x86_64 it is built from the same sources with
the x86-64 code generator (`codegen` in `overrides.json`) and nothing changed in them: it makes an image of the
core library in a few seconds, and a start from it is faster than from the jar's dex. `smoke/boot-image.sh`
runs on the build, on the unpacked archive on Ubuntu 22.04 and, with a prebuilt `classes.dex` and no JDK
(`SMOKE_DEX`), on Ubuntu 24.04.

The interpreter there is nterp, ART's assembly one (arm64 only).
MemMap first tries one fixed address for the window (`kHeapWindowFixedBase`, 2 TB), so `WINDOW_REF`,
one `movk`, turns a 32-bit reference into an address before each load that needs it, with no
register set aside. Registers and frames keep references as 32 bits, as everywhere in ART, and the
C++ entry points add the base to the ones they are given (`QuickRefArg`). A null reference reads
at the base plus the offset, which the fault handler takes for a null check. When something else has
that address, and with `-Xint`, the slower switch interpreter runs and there is no JIT.

The JIT's code does the same (arm64 only). A reference is 32 bits wherever compiled code keeps one. `HeapOperand` marks its operand
(`MemOperand::WithBaseHigh`, an addition to VIXL), and VIXL puts a `movk` before the load or store;
`EmitHeapWindowBase` is the same for the other uses of a reference as an address (card marking,
atomics, the read barrier's thunks). An intrinsic gets the base on all its reference inputs first,
since their bodies use them as addresses freely. A value that goes to C++ or into `Thread` can have
the base or not: C++ adds it (`QuickRefArg`), and a 64-bit field such as `Thread`'s pending
exception is cleared as 64 bits. Two things stay uncompiled with the window: stubs for native
methods, which run through the generic JNI trampoline, and direct `@CriticalNative` calls.

macOS arm64 differs from what ART assumes in three more places a wrong answer hides in:

- Native stack arguments: Apple packs them by their own
  size, AAPCS64 gives each eight bytes. The generic JNI frame followed AAPCS64, so a native with
  two or more small arguments past the eighth read garbage: `Bitmap.getPixels` got `height` 0 and
  left the array as it was, `Deflater.deflate` returned 2 bytes that didn't inflate. The patch
  covers the generic JNI trampoline, the one path natives take on macOS (the JIT makes no stubs for
  them there).
- Futex timeouts (`shims/darwin/linux/futex.h`): `os_sync_wait_on_address_with_timeout` takes
  nanoseconds whatever its clock. In ticks, every timed wait ended 42 times too early.

- Zeroed memory: ART gives a freed large object (12 KB and
  up) back with `madvise(MADV_DONTNEED)` and takes the next one there to be zero. Only Linux zeroes
  it. On macOS a new array started with the old one's elements, and a new object with the old one's
  mark bit, so the collector took it for marked and freed it while it was in use (a
  `BufferedWriter`'s `char[]` became another thread's `byte[]`).

`smoke/Hello.java` checks all three.

- Memory given back (`ZeroMemory` in `libartbase/base/mem_map.cc`, `RegionSpace::ReleaseFreeRegions`): filling those pages
  with zeros made them real memory for good, and ART does it at the start to memory it never used: the
  collector's mark, allocation and live stacks and the region space's two bitmaps, 8 MB each, and every
  thread's mark stack. New zero pages are mapped over the old ones instead, which returns the memory.
  `smoke/Idle.java` checks it.

What ART reads from Linux's /proc and libunwindstack has a macOS form:
thread and process CPU time, the registers and
native frames of a crash and of a `SIGQUIT` stack dump (the chain of frame pointers, named by
`dladdr`), a crashed thread's name. It also ends a hang: macOS drops an ignored signal that a thread
waits for, so a run started with `SIGQUIT` ignored, as a script's background job is, never got the
signal its signal catcher ends on.

These stay without a macOS form:

- `membarrier`: macOS has none. `ClassLinker` runs a checkpoint instead, as on an old Linux kernel;
  the other users are the JIT and unloaded oat files, which this build doesn't have.
- Niceness per thread: `setpriority` takes a process there, and the kernel's own scale (QoS classes)
  can't be raised again once lowered. Java's priorities are kept and change nothing.
- Netlink and packet sockets, `prctl`, capabilities, `splice` and `memfd_create`: macOS has no such
  calls. They fail with `EAFNOSUPPORT` or `ENOSYS`, as a kernel without them answers.

`../natives` holds native methods of `Parcel`, `Binder`, `MessageQueue`, `Trace` and `Process` for tests that
use Android's framework through layoutlib: its macOS library has none for the first three, and 16.0.1
has none for the last two on either host. `package.sh` builds them into the archive as
`lib/libsimee_natives`.

Soong flags that matter at run time: `-ftrivial-auto-var-init=zero` (ART 16's `InlinedVector`
leaves its size to it; without it reflection asks for gigabytes) and `-DUSE_D8_DESUGAR=1`
(String's layout).

Status (2026-12-19): on Linux x86_64 (clang 19, libc++) the runtime, `core-all.jar`, libcore's
natives and `libicu_jni` build from the tag, and `smoke/smoke.sh` passes with the JIT on: no
system image involved. simee's `scripts/host-art/framework-smoke.sh <dir>/out ...` takes this build too:
with the API 36 image's framework and layoutlib-runtime 16.0.1's `libandroid_runtime` (16.2.x
expects newer framework fields) and fonts, 51,049 of 51,466 framework classes initialize and 19
of its 20 API calls work (Log, Parcel, Matrix, Path, Bitmap, Canvas, Paint text; SQLite
doesn't yet), which R8's host ART 15 couldn't run.

Linux x86_64 (2026-12-28, Ubuntu 22.04, clang 19 from apt.llvm.org, libc++): `smoke/smoke.sh` passes, on the
build and on the unpacked archive (since 2026-12-30 with a boot image made by `bin/dex2oat`). Build on 22.04: the archive needs the glibc of the machine that
built it. The archive then needs glibc 2.35 at most, and of the system only libc, libm and libgcc_s:
libc++, libc++abi, libunwind and libcap are linked in (`-static-libstdc++` in `overrides.json`, which for
clang with libc++ means libc++; `-l:libcap.a`), so `package.sh` puts their license texts, taken from the
installed packages, into `LICENSES/` and names their versions and sources in `LICENSES/README.txt`; it fails without them.
`smoke/gc-linux.sh <dir> [runtime]` makes the collector compact and says which collector ran and whether
this kernel's `UFFDIO_MOVE` was used (ART uses it from 6.12.20, 6.13.8 or 6.14), and that it also works where `userfaultfd` is refused, as in a sandbox. A clean build takes about 20 minutes on 4 cores. The archive is 34.3 MB with `bin/dex2oat` (28.6 MB without), 87 MB unpacked, and the same files pack to the same archive. Like the Mac's, layoutlib 16.0.1's Linux library lacks
the natives of `Binder`, `MessageQueue`, `Parcel`, `PerfettoTrace$Category`, `PerfettoTrackEventExtra`,
`Process` and `Trace`: `natives/` supplies them, as `lib/libsimee_natives.so`.

On macOS arm64 (2026-12-24, layoutlib-runtime 16.0.1's mac-arm library, the API 36 image):
`smoke/smoke.sh` passes, 51,188 of 51,467 framework classes initialize and all 26 of
framework-smoke.sh's calls work, `Bitmap.getPixels`, SQLite, text, a Bundle through a Parcel and a
HandlerThread among them. A clean build takes about 2.5 minutes with 8 jobs on Apple silicon.
