# Building

This repository builds the WPE WebKit engine SDK: a portable tarball that
names no install location. Installing it into a GNUstep domain is the
GNUmakefile's job; see [SDK.md](SDK.md). Most people never build it; they
let `gmake` download the one CI published.

| Stage | What works |
|---|---|
| 1 | The Devuan 6 build image (`scripts/image.sh`, see [IMAGES.md](IMAGES.md)) |
| 2 | Fetching the pinned WebKit checkout |
| 3 | Patches, configure, compile (Devuan 6 amd64) |
| 4 (phase 1) | The relocatable engine, `utils/build-script --archive`, and `gmake install` into any GNUstep domain |
| Later | `webkit-runtime` and one Linux and one FreeBSD/NextBSD SDK per architecture; the Jitsi call test |

## utils/build-script

The one way to build, the same on your machine and in CI. It needs no
GNUstep. It's shaped like Swift's `utils/build-script`, with Apple's build
roots.

```sh
utils/build-script                         # the only preset today: devuan6-amd64
utils/build-script --preset devuan6-amd64  # the same, by name
utils/build-script --fetch-only            # just check out the pinned WebKit commit
utils/build-script --archive               # also pack the SDK into out/archives/ and check it
utils/build-script --test                  # also show the SDK runs from wherever it's unpacked
utils/build-script --minutes 300           # stop compiling after 300 minutes (exit 3)
```

A **preset** is a folder in `targets/`: its `cmake.options` (one option per
line), `target.env` (compilers, build image), `deps.list` (build packages,
see [IMAGES.md](IMAGES.md)) and `runtime.list` (packages the engine loads at
run time).

The **roots**, all overridable from the environment:

| Root | Default | Holds |
|---|---|---|
| `SRCROOT` | `src/` | the WebKit checkout |
| `OBJROOT` | `out/obj/<preset>` | build files (CMake, ninja) |
| `SYMROOT` | `out/sym/<preset>` | debug symbols; reserved, since builds are Release without debug info |
| `DSTROOT` | `out/dst/<preset>` | the staged install, a new folder for each `--archive` run |

Finished SDKs land in `out/archives/`, with `webkit-engine-<preset>-latest.tar.zst`
pointing at the newest. `src/`, `out/` and `obj/` are git-ignored. Nothing
is ever deleted by the scripts; remove old `out/dst/` and `out/archives/`
entries by hand.

### What a build does

Each step is safe to repeat:

1. **Fetch** (`scripts/fetch-source.sh`): checks out the commit in
   `sources.lock` into `SRCROOT/WebKit`: shallow (no history), sparse (no
   tests or websites) and partial. Expect a minute or two and a few GB. It
   fetches only the new commit when the pin moves, and never deletes
   anything: local changes, such as applied patches, are stashed first.
   `WEBKIT_SRC=/path` uses your own checkout instead, as it is.
2. **Patches** (`scripts/apply-patches.sh`): applies `patches/*.patch` in
   name order. Already-applied patches are skipped; a patch that doesn't
   apply stops the build (the pin moved and it needs updating).
3. **Configure** (`scripts/configure.sh`): CMake into `OBJROOT` with the
   preset's options and compilers, only when they changed.
4. **Compile** (`scripts/compile.sh`): ninja, with ccache when it's installed.
   With `--minutes` it stops after that long and exits 3; running it again
   carries on.
5. With `--archive` (`scripts/archive.sh`, then `scripts/check-sdk.sh`):
   install into `DSTROOT`, add the documents, pack the SDK and check it. See
   [SDK.md](SDK.md).
6. With `--test` (`scripts/test-relocation.sh`): unpack the SDK in two
   unrelated places, build `tests/load-page.c` against it, and load a page
   from each; the helper processes must come from that same copy.

The engine is always built with media (GStreamer) and WebRTC (libwebrtc) on.
Expect a couple of hours the first time on four cores, about 20 GB of disk,
and minutes for rebuilds once ccache is warm.

### The build directory

CMake remembers options in `OBJROOT/CMakeCache.txt`. Adding or changing an
option in `cmake.options` takes effect on the next build, but an option
**removed** from the file keeps its old value there. For a clean configure,
build into a new directory instead of deleting the old one:

```sh
OBJROOT=$PWD/out/obj/devuan6-amd64-2 utils/build-script
```

### Patches

`patches/` holds the changes we carry on top of WebKit, each with a header
saying why and when it can go:

- `0001-pkg-config-includedir.patch`: the installed `.pc` files name the
  configured include directory instead of `<prefix>/include`. From
  nextbsd/WebKit; a candidate for upstream.
- `0002-relocatable-install.patch`: the engine finds its helper processes,
  injected bundle, inspector resources and platform modules next to the
  library it was loaded from (`dladdr`), instead of at the paths compiled
  in; the helpers get an `$ORIGIN/..` RUNPATH. This is what lets one build be
  installed into any GNUstep domain. A candidate for upstream.

### Install layout

The configure prefix is a placeholder, `/__webkit_engine__`, that exists
nowhere: anything that still used it would fail visibly, and
`scripts/test-relocation.sh` checks nothing does. Everything the engine looks
up at run time lives under `Libraries/` (data included, `DATADIR` is
`Libraries`), so it keeps its place relative to the library in every GNUstep
layout. The SDK holds only `Libraries/` and `Headers/`.

### Building in the image

CI builds inside `ghcr.io/webkit-on-gnustep/build-devuan6-amd64`, which has
every package in `deps.list` installed. By hand, on any Linux machine with
Docker or Podman:

```sh
docker run -it -v "$PWD:/work" -w /work \
    ghcr.io/webkit-on-gnustep/build-devuan6-amd64 utils/build-script --archive
```

### CI

`.github/workflows/build-devuan6.yml` runs on pull requests that change the
build, on pushes to `main`, and by hand (workflow_dispatch):

1. In the build image: `utils/build-script --minutes 320`, then
   `utils/build-script --test` (archive, check, run from two places), then
   `gmake install` into the LOCAL and USER domains with Debian's
   gnustep-make, loading a page from each and uninstalling
   (`scripts/test-gmake-install.sh`). ccache is restored from the last run
   and saved at the end, even after a failure or a timeout. The SDK is
   attached to the run.
2. On a bare Devuan 6 and a plain Debian 13 system: install the SDK's
   `RUNTIME-DEPENDS` and nothing else, then `scripts/check-sdk.sh --installed`.
3. On `main` only, when both pass: publish the SDK to the `continuous`
   release, which `gmake` downloads from.

The run summary shows the result, the library and SDK sizes, disk use and
the ccache statistics.

## Moving the pin

Until WPE 2.56 ships (around March 2027) the pin is a commit on WebKit's
`main` branch, because no WebKit release has WebRTC yet. After that it moves
to `wpewebkit-2.56.x` release tags.

To move it:

1. Make sure the commit is in our mirror (the mirror is synced from upstream;
   until that's automated, use "Sync fork" on GitHub).
2. In a pull request, change `WEBKIT_COMMIT`, `WEBKIT_COMMIT_BRANCH` and
   `WEBKIT_COMMIT_DATE` in `sources.lock`.
3. CI fetches and builds it, and the patches must still apply.

Pin bumps on `main` are deliberate, never automatic: `main` has no release
testing, so every bump needs a build and a call test before it merges.

## Build image

Linux builds run in a pinned image made from the target's own distribution.
See [IMAGES.md](IMAGES.md).
