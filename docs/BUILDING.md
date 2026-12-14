# Building

This repository builds the WPE WebKit engine SDK. It's being built up in
stages, one pull request at a time; this page grows with it.

| Stage | What works |
|---|---|
| 1 | The Devuan 6 build image (`scripts/image.sh`, see [IMAGES.md](IMAGES.md)) |
| 2 | `./build.sh fetch`: the pinned WebKit checkout |
| 3 and later | Configuring and compiling the engine, the SDK, other targets |

## Quick start

```sh
git clone https://github.com/webkit-on-gnustep/webkit-engine
cd webkit-engine
./build.sh fetch
```

Works anywhere with `git` and a POSIX `sh`: Linux, NextBSD, FreeBSD, macOS.

## ./build.sh

`./build.sh` is the one entry point, the same on your machine and in CI.

| Step | Does | Status |
|---|---|---|
| `fetch` | Checks out the pinned WebKit commit into `src/WebKit` | works |
| `deps` | Installs what's missing for this OS, asking first | later |
| `build` | Applies patches, configures, compiles | later |
| `sdk` | Packages the engine SDK into `out/` | later |
| `check` | Checks the SDK | later |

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
