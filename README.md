# webkit-engine

Builds the WPE WebKit engine SDK for GNUstep desktops: a pinned commit of
[webkit-on-gnustep/WebKit](https://github.com/webkit-on-gnustep/WebKit) (a
mirror of upstream WebKit), plus a short list of patches, built the same way
on your machine and in CI.

The SDK is what `webkit-framework` (WebKit.framework for GNUstep) builds
against and runs on. It has no GNUstep in it.

**Work in progress.** This repository is being built up one small pull request
at a time. Today it builds the SDK for Devuan 6 amd64 (it also runs on
Debian 13): see [docs/BUILDING.md](docs/BUILDING.md) and
[docs/SDK.md](docs/SDK.md).

## License

BSD-2-Clause for the files written for this repository (see `LICENSE`).
WebKit and the libraries it uses keep their own licenses.
