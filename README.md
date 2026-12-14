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
at a time. Today there's one SDK, for Devuan 6 and Debian 13 on amd64. See
[docs/SDK.md](docs/SDK.md) and [docs/BUILDING.md](docs/BUILDING.md).

## License

BSD-2-Clause for the files written for this repository (see `LICENSE`).
WebKit and the libraries it uses keep their own licenses.
