# webkit-engine SDK: notices

This SDK is WPE WebKit, built by
[webkit-on-gnustep/webkit-engine](https://github.com/webkit-on-gnustep/webkit-engine)
from the WebKit commit named in `BUILD-INFO`, with the patches listed there.
Its source is that commit of
[webkit-on-gnustep/WebKit](https://github.com/webkit-on-gnustep/WebKit) (a
mirror of [WebKit](https://github.com/WebKit/WebKit)) plus the `patches/`
directory of webkit-engine at the engine commit in `BUILD-INFO`.

WebKit and the libraries bundled with it keep their own licenses. The license
texts are in `LICENSES/`, next to this file; they're copied from the WebKit
source, and only for the bundled code this build actually uses:

| Files in `LICENSES/` | Covers |
|---|---|
| `WebKit-*`, `JavaScriptCore-*` | WebKit: WTF, JavaScriptCore, WebCore, WebKit, WPEPlatform. Parts are under the GNU LGPL (2 and 2.1), parts under BSD-style terms; each source file says which. |
| `WTF-*` | Code WTF carries from LLVM, libc++, SIMDe and zmij |
| `ANGLE.txt` | ANGLE (OpenGL ES on top of the system's GL) |
| `Skia.txt` | Skia (2D graphics) |
| `xdgmime-README.txt` | xdgmime (MIME type lookup); its README states its license |
| `pdf.js.txt`, `capstone.txt` | pdf.js and Capstone, when the build uses them |
| `libwebrtc*` | libwebrtc (WebRTC), its patent grant, and its list of third-party code |
| `abseil-cpp.txt`, `boringssl.txt`, `crc32c.txt`, `libsrtp.txt`, `libvpx*`, `libwebm.txt`, `libyuv.txt`, `opus.txt`, `pffft.txt`, `rnnoise.txt`, `sframe.txt` | Libraries bundled in libwebrtc, when the build uses them |

The libraries the SDK links to from the system (GLib, libsoup, GStreamer,
ICU, and the others in `RUNTIME-DEPENDS`) aren't part of the SDK; they come
with their packages and their own licenses.

The scripts that build the SDK are BSD-2-Clause (see webkit-engine's
`LICENSE`).
