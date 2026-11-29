# SQLite, vendored

The store of `lampd`'s engine (D210). It is in `lampd` alone: the Mac app has the
system's SQLite for its search index, the iPhone has none, and the Core needs
none (`Scripts/check-app-links.sh` holds the app to that).

| | |
|---|---|
| Upstream | https://sqlite.org |
| Release | `3.54.1`, 16 October 2026 |
| Archive | `https://sqlite.org/2026/sqlite-amalgamation-3540100.zip` |
| SHA3-256, as sqlite.org publishes it | `92281c86e2957f9b9305890f9ac04204caa7b677cc868dc326d942689df28e30` |
| SHA-256 of `sqlite3.c` | `0c657666d819f261cc4007526ad57e1669de9949df7a8ea847aa284a2bf0ee52` |
| SHA-256 of `sqlite3.h` | `d6c84557261893439b341d2e6c35187ae3ea24fbfd843ad94616f72d89242b8c` |
| Licence | public domain; the blessing is in [LICENSE](LICENSE) |

## Why the amalgamation, not a system library

`lampd` is one static binary built with the Static Linux SDK, and that SDK has
no `libsqlite3.a` (it has libcurl, libxml2, zlib and no SQLite). A dynamic one is
what `lampd` must not have: an update of the machine would move under a running
service (ADR-65 point 2). The amalgamation is one C file; it builds with the SDK's
own clang and musl, and what runs is what is read.

## What was copied, and what was left out

Copied unmodified: `sqlite3.c`, `sqlite3.h`. Left out: `shell.c` (the command-line
shell) and `sqlite3ext.h` (loadable extensions, compiled out). Added:
`include/module.modulemap`. There is no local patch.

The compile-time options are in `Package.swift`: no extensions loaded, double
quotes are names and never strings, foreign keys on, `synchronous=FULL` in WAL
too, no shared cache.

## Updating

Download the new amalgamation, compare its SHA3-256 with the one on
https://sqlite.org/download.html, replace the two files, write the new hashes
here, run `Scripts/test-lampd.sh` and `Scripts/lampd-build.sh`.
