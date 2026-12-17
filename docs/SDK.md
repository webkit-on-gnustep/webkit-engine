# The engine SDK

The engine SDK is what this repository publishes: WPE WebKit, built from the
pinned commit with our patches, as a portable tarball that names no install
location. It has no GNUstep in it. `webkit-framework` (WebKit.framework)
builds against it once it's installed into a GNUstep domain.

There's one portable SDK per architecture for Linux, `linux-amd64` and
`linux-arm64`, for any distribution with glibc 2.31 or newer: it carries
its own GLib, libsoup, GStreamer and FFmpeg from `webkit-runtime` and leaves
only graphics, X11, fonts, sound and libc to the system. gmake picks it on
any glibc Linux. For FreeBSD 15.1 or newer 15.x and NextBSD 27 there are
`freebsd15-amd64` and `freebsd15-arm64`, built the same way against a
FreeBSD 15.1 sysroot; gmake picks them there. (The earlier `devuan6-amd64` SDK, built against Devuan 6's
own packages, is retired.) The FreeBSD SDKs carry their own libintl,
linked into their libraries with hidden symbols (webkit-runtime#18), so
they need no `libintl.so.8` from the system and never take the place of the
one other libraries use; Linux's glibc has gettext.

NextBSD's own features come with every SDK and switch on only where
NextBSD provides what they use:

- **Screen sharing** (`getDisplayMedia`) through NextBSD's window server,
  when GStreamer finds the `wsdisplay` plugin's device provider; otherwise
  the desktop portal and PipeWire, as before (patch 0016).
- **Speakers** listed to pages, so a call can choose one with `setSinkId()`
  (0015).

NextBSD's own GStreamer plugins (`wsdisplay` for the screen, `camerad` for
cameras, `audiod` for Sound's device names and an output that changes
mid-call) come from
[gstreamer-plugins](https://github.com/webkit-on-gnustep/gstreamer-plugins),
installed into a domain's `Library/WebKit/GStreamer`, which WebKit.framework
puts on the SDK's GStreamer plugin path. The SDK itself carries nothing
NextBSD-only.
- **Fonts**: with no font configured for the generic families (NextBSD
  ships Inter and JetBrains Mono only), the last-resort font is an installed
  one, not an empty font with no height (0014).
- **VP9 and AV1** video no longer grow GPU memory with Mesa (0013; every
  platform).
- **Local files** get their type from their extension (`.html`, `.css`,
  `.svg`, images, video…) on systems with no MIME database, such as FreeBSD
  and NextBSD, so `file:///page.html` shows the page, not its source (0017;
  every platform, used only where the system has no answer).

## Installing it: gmake

The GNUmakefile is an ordinary gnustep-make project. It builds nothing:

```sh
. /System/Library/Makefiles/GNUstep.sh   # wherever your layout puts it
gmake                 # check this system, get the SDK for it, stage it in obj/
gmake install         # into the domain GNUstep.sh selects (LOCAL by default)
gmake install GNUSTEP_INSTALLATION_DOMAIN=SYSTEM
gmake uninstall       # remove exactly what install put there
```

### What gmake does

1. **Checks the C library.** Linux: glibc at least the version the SDK
   needs (`getconf GNU_LIBC_VERSION`); musl systems aren't supported.
   FreeBSD and NextBSD: the userland release.
2. **Finds the SDK**, the first that exists:
   - `SDK=/path/to.tar.zst`;
   - your own `utils/build-script --archive` result in `out/archives/`;
   - what's already staged in `obj/`;
   - a download of this platform's SDK from the release named by
     `ENGINE_RELEASE` (default `continuous`). `NO_DOWNLOAD=yes` turns
     downloading off.
   A system with no SDK stops with "<system> is not supported" and the list
   of supported ones.
3. **Verifies it:** its `.sha256` when there is one, that it's for this
   platform, and its `REQUIREMENTS`: the minimum C library and the system
   libraries it links to (looked up by name in the dynamic linker's cache or
   folders). Missing libraries are named, with the `apt-get` command for the
   packages behind them. gmake never installs packages itself.
4. **Stages it** in `obj/webkit-engine/`. Running `gmake` again with the
   same SDK does nothing.

`gmake install` copies the staged `Libraries/` into the domain's Libraries
folder and `Headers/` into its Headers folder, rewrites the `.pc` files to
those folders, and writes a receipt (the list of installed files) to
`Libraries/wpe-webkit-2.0/webkit-engine.receipt`. Installing again replaces
the earlier engine in that domain. `gmake uninstall` removes exactly the
files in the receipt and the engine's own folders, never the domain's.
`DESTDIR` works for packagers. `gmake clean` cleans `obj/` only.

### Finding the library at run time

Like any GNUstep library, the engine's library is found through the dynamic
linker's search path: SYSTEM's Libraries folder is on it on NextBSD and
Gershwin, and `GNUstep.sh` adds the domains' Libraries folders to
`LD_LIBRARY_PATH`. The helper processes find the library next to them by
themselves (`$ORIGIN/..`).

## What's in it

```
webkit-engine-<WPE version>-<WebKit commit>-<platform>/
  Libraries/                   → the domain's Libraries folder
    libWPEWebKit-2.0.so*
    pkgconfig/wpe-*.pc
    wpe-webkit-2.0/            helper processes, injected bundle, inspector resources
  Headers/                     → the domain's Headers folder
  Documentation/               BUILD-INFO, REQUIREMENTS, RUNTIME-DEPENDS, NOTICE.md, LICENSES/
  MANIFEST                     every file in the SDK
```

The libraries and programs are stripped. The only RUNPATH is the helpers'
`$ORIGIN/..`. The `.pc` files name the configure placeholder
(`/__webkit_engine__`) until `gmake install` rewrites them.

- **BUILD-INFO:** what it was built from, in shell syntax: the WebKit and
  engine commits, the patches, the build image, the compiler, when.
- **REQUIREMENTS:** what a system needs, in shell syntax, read by gmake: the
  platform, the C library and its minimum version (the newest glibc symbol
  version any file uses), and the system libraries by soname.
- **RUNTIME-DEPENDS:** the Devuan/Debian packages behind those libraries,
  plus the ones loaded at run time (`glib-networking`, the GStreamer
  plugins, from `targets/<preset>/runtime.list`).
- **NOTICE.md and LICENSES/:** WebKit and the libraries bundled with it keep
  their own licenses. `LICENSES/sources.list` names the texts to include;
  a text goes in when the build uses that part, and packing stops if the
  build uses bundled code with no line there.

## Checking it

`scripts/check-sdk.sh [--installed] <sdk.tar.zst>` unpacks the SDK into a new
directory and checks: the layout; the contents; that MANIFEST lists exactly
the files; no static or libtool libraries; the only RUNPATH is the helpers'
`$ORIGIN/..`; every library finds every library it needs; the `.pc` files
name only the placeholder; and no build paths in text files. With
`--installed` it also checks every `RUNTIME-DEPENDS` package is installed.

`scripts/test-relocation.sh <sdk.tar.zst>` unpacks it in two unrelated
places (one with a space in its path), builds `tests/load-page.c` against
it, and loads a page from each; the helpers that ran must come from that
copy.

`scripts/test-gmake-install.sh <domain>` does the whole user path with
`GNUstep.sh` sourced: `gmake install`, build and run `load-page` against the
installed engine, `gmake uninstall`, and check nothing is left.

## Getting it without gmake

Pushes to `main` publish the SDK to the
[`continuous` release](https://github.com/webkit-on-gnustep/webkit-engine/releases/tag/continuous)
after the checks pass: `webkit-engine-<platform>.tar.zst` with its `.sha256`,
`.BUILD-INFO`, `.REQUIREMENTS` and `.RUNTIME-DEPENDS`. Pull requests attach
the same files to their CI run.
