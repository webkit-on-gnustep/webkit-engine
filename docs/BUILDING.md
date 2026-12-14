# Building

This repository builds the WPE WebKit engine SDK. It's being built up in
stages, one pull request at a time; this page grows with it.

| Stage | What works |
|---|---|
| 1 | The Devuan 6 build image (`scripts/image.sh`, see [IMAGES.md](IMAGES.md)) |
| 2 | `./build.sh fetch`: the pinned WebKit checkout |
| 3 | `./build.sh build`: patches, configure, compile (Devuan 6 amd64) |
| 4 | `./build.sh sdk` and `./build.sh check`: the engine SDK (see [SDK.md](SDK.md)) |
| 5 and later | A Jitsi call test, native builds, NextBSD targets |

## Quick start

```sh
git clone https://github.com/webkit-on-gnustep/webkit-engine
cd webkit-engine
./build.sh fetch
```

`fetch` works anywhere with `git` and a POSIX `sh`: Linux, NextBSD, FreeBSD,
macOS. To build, you need the packages in the target's `deps.list`; the
easiest way is the build image (see [Building in the image](#building-in-the-image)).

## ./build.sh

`./build.sh` is the one entry point, the same on your machine and in CI.

| Step | Does | Status |
|---|---|---|
| `fetch` | Checks out the pinned WebKit commit into `src/WebKit` | works |
| `deps` | Installs what's missing for this OS, asking first | later |
| `build` | Applies patches, configures, compiles | works |
| `sdk` | Packages the engine SDK into `out/sdk/<target>/latest/` | works |
| `check` | Unpacks the SDK and checks it | works |

## The WebKit source: `./build.sh fetch`

`sources.lock` names the source every build uses:

- `WEBKIT_REPO`: [webkit-on-gnustep/WebKit](https://github.com/webkit-on-gnustep/WebKit),
  our mirror of upstream WebKit
- `WEBKIT_COMMIT`: the one commit to build

`./build.sh fetch` checks that commit out into `src/WebKit` (git-ignored):

- **Shallow:** just that commit, no history.
- **Sparse:** everything except tests, benchmarks and websites
  (`scripts/sparse-checkout.list`), which the build doesn't use and which are
  most of WebKit's size.
- **Partial:** file contents are only downloaded for what's checked out.

Expect a minute or two and a checkout of a few GB. Running it again does
nothing if `src/WebKit` is already at the pin, and fetches only the new commit
if the pin moved. It never deletes anything.

### Using your own checkout

For upstream work you may want a full WebKit clone with history:

```sh
WEBKIT_SRC=/path/to/WebKit ./build.sh fetch
```

That checkout is used as it is. If it isn't at the pinned commit you get a
warning; nothing in it is changed.

### Why not a git submodule

A submodule would make `git clone --recursive`, and CI checkouts with
submodules, pull all of WebKit: many GB of history and test suites. Sparse
checkouts inside submodules are also awkward. `sources.lock` records the pin
in plain text instead.

## Building: `./build.sh build`

```sh
./build.sh build                          # the only target today: devuan6-amd64
./build.sh build --target devuan6-amd64   # the same, by name
./build.sh build --minutes 300            # stop after 300 minutes (exit 3)
```

It does three things, each safe to repeat:

1. **Patches** (`scripts/apply-patches.sh`): applies `patches/*.patch` in name
   order to the checkout. Already-applied patches are skipped. A patch that
   doesn't apply stops the build: the pin moved and the patch needs updating.
2. **Configure** (`scripts/configure.sh`): runs CMake into
   `out/build/<target>` with the options in `targets/<target>/cmake.options`
   (one per line, used as written) and the compilers in
   `targets/<target>/target.env`. It's skipped when neither file changed
   since the last configure.
3. **Compile** (`scripts/compile.sh`): runs ninja. With `--minutes` it stops
   after that long and exits 3; running it again carries on.

The engine is always built with media (GStreamer) and WebRTC (libwebrtc) on,
the configuration NextBSD builds today. Expect a few hours the first time on
four cores, about 20 GB of disk, and minutes for rebuilds once ccache is warm.

### The build directory

CMake remembers options in `out/build/<target>/CMakeCache.txt`. Adding or
changing an option in `cmake.options` takes effect on the next build, but an
option **removed** from the file keeps its old value there. For a clean
configure, build into a new directory instead of deleting the old one:

```sh
BUILD_DIR=$PWD/out/build/devuan6-amd64-2 ./build.sh build
```

### Patches

`patches/` holds the changes we carry on top of WebKit, each with a header
saying why and when it can go. Today:

- `0001-pkg-config-includedir.patch`: the installed `.pc` files name the
  configured include directory (`/System/Library/Headers`) instead of
  `<prefix>/include`. From nextbsd/WebKit; a candidate for upstream.

Patches change files in the checkout. When the pin moves, `./build.sh fetch`
stashes those changes (`git stash`) before checking out the new commit, and
the next build applies the patches again. With `WEBKIT_SRC`, the patches are
applied to your checkout too.

### Building in the image

CI builds inside `ghcr.io/webkit-on-gnustep/build-devuan6-amd64`, which has
every package in `deps.list` installed. By hand, on any Linux machine with
Docker or Podman:

```sh
docker run -it -v "$PWD:/work" -w /work \
    ghcr.io/webkit-on-gnustep/build-devuan6-amd64 ./build.sh build
```

A `--container` option that does this for you comes in a later stage.

### CI

`.github/workflows/build-devuan6.yml` runs on pull requests that change the
build, on pushes to `main`, and by hand (workflow_dispatch):

1. In the build image: `./build.sh fetch`, `./build.sh build --minutes 320`,
   `./build.sh sdk`, `./build.sh check`. ccache is restored from the last run
   and saved at the end, even after a failure or a timeout, so a run that
   doesn't finish can be re-run to carry on. The SDK is attached to the run.
2. On a bare Devuan 6 and a plain Debian 13 system: install the SDK's
   `RUNTIME-DEPENDS` and nothing else, then `scripts/check-sdk.sh --installed`.
3. On `main` only, when both pass: publish the SDK to the `continuous`
   release (see [SDK.md](SDK.md)).

The run summary shows the result, the library and SDK sizes, disk use and the
ccache statistics.

## Moving the pin

Until WPE 2.56 ships (around March 2027) the pin is a commit on WebKit's
`main` branch, because no WebKit release has WebRTC yet. After that it moves
to `wpewebkit-2.56.x` release tags.

To move it:

1. Make sure the commit is in our mirror (the mirror is synced from upstream;
   until that's automated, use "Sync fork" on GitHub).
2. In a pull request, change `WEBKIT_COMMIT`, `WEBKIT_COMMIT_BRANCH` and
   `WEBKIT_COMMIT_DATE` in `sources.lock`.
3. CI fetches it (`.github/workflows/fetch.yml`); later stages also build and
   test it.

Pin bumps on `main` are deliberate, never automatic: `main` has no release
testing, so every bump needs a build and a call test before it merges.

## Build image

Linux builds run in a pinned image made from the target's own distribution.
See [IMAGES.md](IMAGES.md).
