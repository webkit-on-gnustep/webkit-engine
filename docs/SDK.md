# The engine SDK

The engine SDK is what this repository publishes: WPE WebKit, built from the
pinned commit with our patches, laid out for a GNUstep system that uses the
`/System/Library` layout. It has no GNUstep in it. `webkit-framework`
(WebKit.framework) builds against it and runs on it.

## Getting it

- **From CI:** pushes to `main` publish it to the
  [`continuous` release](https://github.com/webkit-on-gnustep/webkit-engine/releases/tag/continuous)
  after the checks pass. Each target has four files there:
  `webkit-engine-sdk-<target>.tar.zst`, its `.sha256`, `.BUILD-INFO` and
  `.RUNTIME-DEPENDS`. Pull requests attach the same files to their CI run.
- **Built yourself:** `./build.sh build`, then `./build.sh sdk`.

## What's in it

The tarball holds one directory, `System/`, so it unpacks into place with
`tar -C /`:

| Path | What |
|---|---|
| `System/Library/Libraries/` | `libWPEWebKit-2.0.so*`, `libWPEPlatform-2.0.so*`, `pkgconfig/*.pc` |
| `System/Library/Libraries/wpe-webkit-2.0/` | The helper processes (`WPEWebProcess`, `WPENetworkProcess`, ...) and the web process extension directory |
| `System/Library/Headers/` | `wpe-webkit-2.0/` and `wpe-platform-2.0/` headers |
| `System/Library/Application Support/` | Data WebKit installs (translations) |
| `System/Library/Documentation/webkit-engine/` | `BUILD-INFO`, `RUNTIME-DEPENDS`, `NOTICE.md`, `LICENSES/` |

The libraries and programs are stripped and have no RPATH, so
`/System/Library/Libraries` must be in the dynamic linker's search path. A
GNUstep system with this layout already has it there.

### BUILD-INFO

What the SDK was built from, in shell syntax: the target, the WPE version, the
WebKit commit, the webkit-engine commit, the patches, the build image, the
compiler and when.

### RUNTIME-DEPENDS

The packages the SDK needs at run time:

- **Linked:** for every library the SDK's libraries and programs link to
  directly, the package that provides it. `./build.sh sdk` works this out
  from the build image, so it's exact for that system: nothing missing,
  nothing extra. Each line shows the libraries the package is there for.
- **Loaded at run time:** packages nothing links to but the engine loads:
  TLS for libsoup (`glib-networking`) and the GStreamer plugins. These come
  from `targets/<target>/runtime.list`.

To install them on Devuan or Debian:

```sh
apt-get install --no-install-recommends $(sed 's/#.*//' RUNTIME-DEPENDS)
```

Building against the SDK also needs the `-dev` packages the headers include
(GLib and libsoup); the build image has them.

### NOTICE.md and LICENSES

WebKit and the libraries bundled with it keep their own licenses.
`LICENSES/sources.list` names the license texts that go into the SDK and
which part of the source each one covers. A text goes in when the build uses
that part, and `./build.sh sdk` stops if the build uses bundled code that has
no line in the list.

## Checking it: ./build.sh check

```sh
./build.sh check                        # the latest SDK for the only target
./build.sh check path/to/sdk.tar.zst    # a downloaded one
./build.sh check --installed sdk.tar.zst  # also: RUNTIME-DEPENDS are installed
```

It unpacks the tarball into a new directory and checks:

- **Layout:** everything is under the paths above.
- **Contents:** the libraries, helper processes, headers, `.pc` files and
  documents are there.
- **No extras:** no static or libtool libraries, no RPATH/RUNPATH.
- **Libraries:** every library and program finds every library it needs.
- **pkg-config:** each `.pc` file's `libdir` and `includedir` exist in the
  SDK.
- **Paths:** no text file names the build machine's directories.

CI runs it in the build image, then again on a bare Devuan 6 and a plain
Debian 13 system that have only the packages in `RUNTIME-DEPENDS` installed.
That's where "every library found" means something: the build image has
everything.

## Where the files go

Every `./build.sh sdk` writes a new directory, `out/sdk/<target>/<date-time>/`,
and points `out/sdk/<target>/latest` at it. Inside: the tarball, its
`.sha256`, `.BUILD-INFO` and `.RUNTIME-DEPENDS`, the unpacked tree in `root/`
and the install log. Nothing is deleted; remove old runs by hand.
