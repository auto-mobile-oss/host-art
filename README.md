# Host ART

Android's runtime (ART) and core libraries, built to run on a desktop computer without an emulator. [simee](https://github.com/auto-mobile-oss/simee) uses it to run an Android project's unit tests on Android's own runtime (`simee host-test`).

The simee project builds this from Android's published sources. It is not an official Android build, and Google doesn't support it. Android is a trademark of Google LLC.

## What is here

| Path | What it is |
| --- | --- |
| `src/` | 31 repositories of the Android Open Source Project at `android-16.0.0_r4`, in Android's own directory layout, with the changes below |
| `build/` | The build, packaging and test scripts. They replace Android's build system (Soong). See [build/README.md](build/README.md). |
| `natives/` | Native methods of a few framework classes that the macOS and Linux builds of layoutlib leave out |

## What was changed

Each repository was imported unmodified, one commit each. The commit names the upstream repository, commit and tree. To check one, compare `git rev-parse <import commit>:src/art` with the tree of the upstream commit.

simee's changes follow as separate commits, and each changed file says so in its first line:

```bash
git log --oneline -- src
```

Most of them make ART run on macOS arm64, where Android no longer builds it; a few let it build with the glibc and kernel headers of Ubuntu 22.04.

## Releases

A release is built from its tag by [`release.yml`](.github/workflows/release.yml), from a source archive of that tag. The tag's source is the complete source of the files in the release. A published release is never replaced.

A release has two archives, one for Apple silicon Macs and one for Linux x86_64 (glibc 2.35 or later). Each holds `bin/dalvikvm64`, `bin/dex2oat` (the compiler, with which simee makes a boot image on the user's own machine) and the libraries they load. The release is created only when both have been built and checked, and its notes have both pins (size and SHA-256).

The Linux archive is built, checked and packed by [`linux.yml`](.github/workflows/linux.yml) on Ubuntu 22.04 and checked on Ubuntu 24.04. A pull request that changes the build runs it and keeps the archive as a workflow artifact; `release.yml` calls it for a tag. Neither publishes anything but a tag's run of `release.yml`.

## Build it

You need Xcode's command line tools (or clang 19 with libc++ on Linux), ninja, Python 3 and JDK 21:

```bash
build/build.sh /tmp/host-art
```

```bash
build/smoke/smoke.sh /tmp/host-art
```

The build downloads one tool, R8 9.6.3, and checks its SHA-256.

## Licenses

See [LICENSE.md](LICENSE.md).
