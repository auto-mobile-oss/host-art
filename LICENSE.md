# Licenses

There is no single license for this repository.

- **`src/`**: each directory keeps its own license, in its `NOTICE`, `LICENSE` or `COPYING` files and in the headers of its files. ART is under the Apache License 2.0. Most of the core libraries (`src/libcore/ojluni`) come from OpenJDK and are under the GPL 2.0 with the Classpath Exception. Others are under BSD, MIT, Unicode, zlib and similar licenses. simee's changes to a file are under that file's license.
- **Everything else** (`build/`, `natives/` and the files here) is under the [Apache License 2.0](LICENSES/Apache-2.0.txt), except `build/shims/darwin/elf.h`, which is from musl and under the MIT license at its top.

A release archive holds a copy of the licenses in `LICENSES/`.
