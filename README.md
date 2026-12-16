# webkit-engine

Builds the WPE WebKit engine SDK for GNUstep desktops: a pinned commit of
[webkit-on-gnustep/WebKit](https://github.com/webkit-on-gnustep/WebKit) (a
mirror of upstream WebKit), plus a short list of patches, built the same way
on your machine and in CI.

The SDK is a portable tarball with no GNUstep in it; it installs into any
GNUstep domain like any GNUstep package, and `webkit-framework`
(WebKit.framework for GNUstep) builds against it there:

```sh
. /System/Library/Makefiles/GNUstep.sh    # wherever your layout puts it
gmake && gmake install                    # get the SDK for this system, install it
```

Building the SDK yourself: `utils/build-script --archive`.

**Work in progress.** This repository is being built up one small pull request
at a time. The SDKs are `linux-amd64` and `linux-arm64`, for any Linux with glibc 2.31
or newer, and `freebsd15-amd64` and `freebsd15-arm64`, for FreeBSD 15.1 or newer
15.x and NextBSD 27. See
[docs/SDK.md](docs/SDK.md) and [docs/BUILDING.md](docs/BUILDING.md).

## License

BSD-2-Clause for the files written for this repository (see `LICENSE`).
WebKit and the libraries it uses keep their own licenses.
