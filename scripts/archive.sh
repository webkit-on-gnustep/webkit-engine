#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# archive.sh <preset>: install the built engine into DSTROOT and pack it as a
# portable engine SDK. Called by utils/build-script --archive. See docs/SDK.md.
#
# 1. cmake --install --strip with DESTDIR=DSTROOT. The configure prefix is a
#    placeholder (/__webkit_engine__), so only the folders below it are kept:
#    Libraries/ and Headers/, named after the GNUstep folders gmake install
#    puts them in. Nothing in the archive names an install location.
# 2. Documentation/: BUILD-INFO, REQUIREMENTS (what gmake checks), RUNTIME-
#    DEPENDS (the Devuan packages behind them), NOTICE.md, LICENSES/.
# 3. MANIFEST (every file), then <name>.tar.zst in ARCHIVES with its .sha256.
#
# A preset built against webkit-runtime (RUNTIME_PRESET in target.env) also
# carries the runtime's shared libraries, GIO modules, GStreamer plugins and
# plugin scanner in Libraries/wpe-webkit-2.0/runtime/, and every other ELF
# file gets a RUNPATH relative to $ORIGIN that reaches Libraries/ and that
# folder (patch 0003 points GIO and GStreamer at their modules there). Its
# requirements are the libraries left to the OS, checked against the sysroot
# it was built with rather than this machine's packages.
#
# Environment (utils/build-script sets them): BUILD_DIR (OBJROOT), DSTROOT,
# ARCHIVES, WEBKIT_SRC. Each run stages into a new DSTROOT/<date-time>/;
# nothing is deleted.

set -eu

die() { echo "archive: $*" >&2; exit 1; }
say() { echo "archive: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: archive.sh <preset>}
tdir=$root/targets/$preset
[ -f "$tdir/target.env" ] || die "no targets/$preset"
src=${WEBKIT_SRC:-$root/src/WebKit}
build=${BUILD_DIR:-$root/out/obj/$preset}
dstbase=${DSTROOT:-$root/out/dst/$preset}
archives=${ARCHIVES:-$root/out/archives}
placeholder=/__webkit_engine__
[ -f "$build/build.ninja" ] || die "$build isn't built (run utils/build-script --preset $preset)"

# shellcheck disable=SC1090
. "$tdir/target.env"
if [ -n "${RUNTIME_PRESET:-}" ]; then
	tools="cmake ninja readelf patchelf llvm-strip tar zstd sha256sum"
else
	tools="cmake ninja readelf ldconfig dpkg tar zstd sha256sum"
fi
for t in $tools; do
	command -v "$t" >/dev/null 2>&1 || [ -x "/sbin/$t" ] || die "needs $t"
done
ldconfig=$(command -v ldconfig || echo /sbin/ldconfig)
# shellcheck disable=SC1091
. "$root/sources.lock"
export LANG=C.UTF-8 LC_ALL=C.UTF-8

# Bring the build up to date first. A finished build takes seconds here
# (WebKit always has a few steps ninja re-runs, so "ninja -n" never comes
# back empty); an unfinished one is finished, or stops the archive if it fails.
say "checking the build is up to date"
ninja -C "$build" >"$build/.archive-ninja.log" 2>&1 ||
	die "the build doesn't finish (see $build/.archive-ninja.log)"

run=$dstbase/$(date -u +%Y%m%d-%H%M%S)
[ -e "$run" ] && die "$run already exists"
mkdir -p "$run" "$archives"
work=$run/.work
mkdir -p "$work"

# 1. Install.
say "installing into $run"
DESTDIR=$run cmake --install "$build" --strip >"$work/install.log" ||
	die "cmake --install failed (see $work/install.log)"
tree=$run$placeholder
[ -d "$tree/Libraries" ] || die "nothing was installed under $placeholder/Libraries"
odd=$(cd "$tree" && ls -A | grep -v -x -e Libraries -e Headers -e Tools || true)
[ -z "$odd" ] || die "installed outside Libraries/ and Headers/: $odd"
if [ -d "$tree/Tools" ]; then
	[ -z "$(ls -A "$tree/Tools")" ] || die "programs were installed in Tools/; the archive has no place for them"
fi

pc=$(find "$tree/Libraries/pkgconfig" -name 'wpe-webkit-*.pc' | head -1)
[ -n "$pc" ] || die "no wpe-webkit .pc file was installed"
wpe_version=$(sed -n 's/^Version: *//p' "$pc")
short=$(printf '%s' "$WEBKIT_COMMIT" | cut -c1-10)
name=webkit-engine-$wpe_version-$short-$preset
sdk=$run/$name
# The placeholder's folder becomes the archive's top folder.
mv "$tree" "$sdk"
[ -d "$sdk/Tools" ] && rmdir "$sdk/Tools"
docs=$sdk/Documentation
mkdir -p "$docs/LICENSES"

# 1b. The bundled runtime, and RUNPATHs that find it.
if [ -n "${RUNTIME_PRESET:-}" ]; then
	tc=$(cd "${OUTROOT:-$root/out}/toolchains/$preset/current" 2>/dev/null && pwd -P) ||
		die "no toolchain for $preset (scripts/fetch-runtime.sh)"
	rt=$tc/sysroot/opt/webkit-runtime
	bundle=$sdk/Libraries/wpe-webkit-2.0/runtime
	say "bundling the runtime ($(sed -n 's/^COMMIT=//p' "$tc/RUNTIME-INFO" | cut -c1-10)) into Libraries/wpe-webkit-2.0/runtime"
	mkdir -p "$bundle/gio/modules" "$bundle/gstreamer-1.0" "$bundle/libexec"
	# Shared libraries with their soname links; static archives stay behind.
	(cd "$rt/lib" && find . -maxdepth 1 -name 'lib*.so*' \( -type f -o -type l \) | sed 's#^\./##' | tar -cf - -T -) |
		tar -C "$bundle" -xf -
	cp "$rt"/lib/gio/modules/*.so "$bundle/gio/modules/"
	cp "$rt"/lib/gstreamer-1.0/*.so "$bundle/gstreamer-1.0/"
	cp "$rt/libexec/gstreamer-1.0/gst-plugin-scanner" "$bundle/libexec/"
	find "$bundle" -type f | while IFS= read -r f; do
		readelf -h "$f" >/dev/null 2>&1 && llvm-strip --strip-unneeded "$f"
	done
	cp "$tc/RUNTIME-INFO" "$docs/RUNTIME-INFO"
	# The headers of the libraries the engine's API passes (GLib, GIO,
	# libsoup), matching the bundled ones, for programs built against it.
	mkdir -p "$sdk/Headers/webkit-runtime" "$bundle/glib-2.0"
	for h in glib-2.0 gio-unix-2.0 libsoup-3.0; do
		cp -R "$rt/include/$h" "$sdk/Headers/webkit-runtime/"
	done
	cp -R "$rt/lib/glib-2.0/include" "$bundle/glib-2.0/"
	# The engine's .pc files take those from the bundle instead of requiring
	# the OS's glib-2.0, gio-2.0, gobject-2.0 and libsoup-3.0: no GLib .pc goes
	# into a domain's pkgconfig, where it would shadow the OS's for other
	# software. Programs linked against it also get a RUNPATH to the bundle.
	for pc in "$sdk"/Libraries/pkgconfig/wpe-*.pc; do
		awk '
		function bundled(m) { return m ~ /^(glib-2\.0|gobject-2\.0|gio-2\.0|gio-unix-2\.0|gmodule-2\.0|libsoup-3\.0)$/ }
		/^Requires(\.private)?:/ {
			split($0, kv, ":"); n = split(kv[2], m, /[ ,]+/); keep = ""
			for (i = 1; i <= n; i++) {
				if (m[i] == "") continue
				if (bundled(m[i])) { took[m[i]] = 1; any = 1 } else keep = keep " " m[i]
			}
			print kv[1] ":" keep; next
		}
		/^Libs:/ { libs = $0; next }
		/^Cflags:/ { cflags = $0; next }
		{ print }
		END {
			if (any) {
				print "runtimedir=${libdir}/wpe-webkit-2.0/runtime"
				c = " -I${includedir}/webkit-runtime/glib-2.0 -I${runtimedir}/glib-2.0/include"
				l = " -L${runtimedir} -Wl,-rpath,${runtimedir}"
				if (took["gio-unix-2.0"]) c = c " -I${includedir}/webkit-runtime/gio-unix-2.0"
				if (took["libsoup-3.0"]) { c = c " -I${includedir}/webkit-runtime/libsoup-3.0"; l = l " -lsoup-3.0" }
				if (took["gio-2.0"] || took["gio-unix-2.0"] || took["libsoup-3.0"]) l = l " -lgio-2.0"
				if (took["gmodule-2.0"]) l = l " -lgmodule-2.0"
				l = l " -lgobject-2.0 -lglib-2.0"
				if (libs == "") libs = "Libs:"; if (cflags == "") cflags = "Cflags:"
				libs = libs l; cflags = cflags c
			}
			if (libs != "") print libs; if (cflags != "") print cflags
		}' "$pc" >"$pc.new"
		mv "$pc.new" "$pc"
	done
	# WPE Platform's public headers include <xkbcommon/xkbcommon.h>, which the
	# OS provides (libxkbcommon0, and its -dev package to build against).
	# WebKit's .pc doesn't say so; require it, so pkg-config names what's
	# missing instead of the compiler failing on the header.
	pc=$sdk/Libraries/pkgconfig/wpe-platform-2.0.pc
	if grep -rqs '#include <xkbcommon/' "$sdk/Headers" && [ -f "$pc" ] &&
	    ! grep -q '^Requires:.*xkbcommon' "$pc"; then
		sed 's/^Requires:\(.*\)$/Requires:\1 xkbcommon/' "$pc" >"$pc.new"
		grep -q '^Requires:' "$pc.new" || echo 'Requires: xkbcommon' >>"$pc.new"
		mv "$pc.new" "$pc"
	fi
	# Every other ELF file: up to Libraries/, and from there to the runtime.
	find "$sdk/Libraries" -type f ! -path "$bundle/*" | while IFS= read -r f; do
		readelf -d "$f" 2>/dev/null | grep -q '(NEEDED)' || continue
		rel=${f#"$sdk/Libraries/"}
		up=$(dirname "$rel" | awk -F/ '$0 == "." { print ""; next } { s = ""; for (i = 1; i <= NF; i++) s = s "/.."; print s }')
		patchelf --set-rpath "\$ORIGIN$up:\$ORIGIN$up/wpe-webkit-2.0/runtime" "$f" ||
			die "patchelf failed on $rel"
	done
fi

# The ELF files, one per line.
elfs=$work/elf.list
find "$sdk" -type f | sort | while IFS= read -r f; do
	if readelf -h "$f" >/dev/null 2>&1; then printf '%s\n' "$f"; fi
done >"$elfs"
[ -s "$elfs" ] || die "no libraries or programs were installed"

# 2a. What the engine needs from the system: the libraries it links to that it
# doesn't carry, the packages they come from, and the newest glibc symbol
# version any of its files uses.
needed=$work/needed.list
while IFS= read -r f; do
	readelf -dW "$f" | sed -n 's/.*(NEEDED).*\[\(.*\)\]$/\1/p'
done <"$elfs" | sort -u >"$needed"
own=$work/own.list
find "$sdk" \( -type f -o -type l \) -name '*.so*' -exec basename {} \; | sort -u >"$own"
external=$(comm -23 "$needed" "$own")

if [ "${OS:-linux}" = freebsd ]; then
	# FreeBSD keeps every old symbol version in libc, so the engine needs the
	# release of the sysroot it was built against (SYSROOT-INFO's RELEASE).
	libc=freebsd
	libc_min=$(sed -n 's/^RELEASE=\([0-9.]*\).*/\1/p' "$tc/sysroot/SYSROOT-INFO")
	[ -n "$libc_min" ] || die "the sysroot names no FreeBSD RELEASE"
else
libc=glibc
libc_min=$(while IFS= read -r f; do readelf -VW "$f"; done <"$elfs" |
	grep -o 'GLIBC_[0-9][0-9.]*' | sed 's/^GLIBC_//' | sort -t. -k1,1n -k2,2n -k3,3n -u | tail -1)
[ -n "$libc_min" ] || die "found no glibc symbol versions in the engine"
# DT_RELR (packed relative relocations) needs glibc 2.36's loader, which
# says so with this version rather than a symbol's.
if while IFS= read -r f; do readelf -VW "$f"; done <"$elfs" | grep -q 'GLIBC_ABI_DT_RELR'; then
	version_ge() { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n | head -1)" = "$2" ]; }
	version_ge "$libc_min" 2.36 || libc_min=2.36
fi
# A portable target names the oldest glibc it promises (target.env): an
# engine that needs more is a build mistake, not a new requirement.
if [ -n "${GLIBC_BASELINE:-}" ] &&
    [ "$(printf '%s\n%s\n' "$libc_min" "$GLIBC_BASELINE" | sort -t. -k1,1n -k2,2n | tail -1)" != "$GLIBC_BASELINE" ]; then
	die "the engine needs glibc $libc_min, newer than this target's baseline $GLIBC_BASELINE"
fi
fi

owner() {	# owner <path>: the package that installed it, or nothing
	for p in "$1" "/usr$1" "$(readlink -f "$1")"; do
		pkg=$(dpkg -S "$p" 2>/dev/null | grep -v '^diversion' | head -1 | cut -d: -f1) || true
		[ -n "$pkg" ] && { printf '%s\n' "$pkg"; return; }
	done
}
pairs=$work/linked.pairs
: >"$pairs"
for so in $external; do
	if [ -n "${RUNTIME_PRESET:-}" ]; then
		# Left to the OS: it has to be in the sysroot the engine was built
		# against, or the build picked up something from this machine.
		found=
		for d in lib/"$TRIPLE" usr/lib/"$TRIPLE" lib usr/lib usr/local/lib; do
			[ -e "$tc/sysroot/$d/$so" ] && { found=1; break; }
		done
		[ -n "$found" ] || die "$so: needed, but it isn't in the sysroot the engine was built against"
		printf '%s %s\n' "-" "$so" >>"$pairs"
		continue
	fi
	path=$("$ldconfig" -p | awk -v s="$so" '$1 == s { print $NF; exit }')
	[ -n "$path" ] || die "$so: needed, but no installed library provides it"
	pkg=$(owner "$path")
	[ -n "$pkg" ] || die "$so: $path doesn't belong to any package"
	printf '%s %s\n' "$pkg" "$so" >>"$pairs"
done
loaded=
[ -f "$tdir/runtime.list" ] &&
	loaded=$(sed 's/#.*//' "$tdir/runtime.list" | awk 'NF { print $1 }' | tr '\n' ' ' | sed 's/ $//')

if [ -n "${RUNTIME_PRESET:-}" ]; then
{
	echo "# What the engine needs from the OS on $preset: the libraries below, which"
	if [ "$libc" = freebsd ]; then
	echo "# FreeBSD $libc_min or newer 15.x (and NextBSD 27) with Mesa, Fontconfig,"
	echo "# FreeType, xkbcommon, libepoxy and libdrm (packages under /usr/local) provides. Its"
	else
	echo "# every glibc $libc_min or newer Linux with Mesa (or another EGL/GLES driver),"
	echo "# Fontconfig, FreeType, xkbcommon, libepoxy, libdrm and ALSA provides. Its"
	fi
	echo "# GLib, libsoup, GStreamer, FFmpeg and the rest are bundled in"
	echo "# Libraries/wpe-webkit-2.0/runtime (Documentation/RUNTIME-INFO)."
	echo "#"
	printf '%s\n' $external
} >"$docs/RUNTIME-DEPENDS"
else
{
	echo "# Packages the engine needs on $preset, for the message gmake prints"
	echo "# when something is missing. Install them with:"
	echo "#   apt-get install --no-install-recommends \$(sed 's/#.*//' RUNTIME-DEPENDS)"
	echo "#"
	echo "# Linked: they provide the libraries the engine links to directly."
	sort "$pairs" | awk '
		$1 != p { if (p != "") printf "%-32s # %s\n", p, s; p = $1; s = $2; next }
		{ s = s " " $2 }
		END { if (p != "") printf "%-32s # %s\n", p, s }'
	if [ -n "$loaded" ]; then
		echo
		echo "# Loaded at run time (targets/$preset/runtime.list)."
		printf '%s\n' $loaded
	fi
} >"$docs/RUNTIME-DEPENDS"
fi

q() { printf "%s='%s'\n" "$1" "$(printf '%s' "$2" | sed "s/'/'\\\\''/g")"; }
{
	echo "# What a system needs to run this engine (shell syntax). gmake reads it"
	echo "# before staging the engine and stops, naming what's missing, if the"
	echo "# system doesn't meet it."
	q PLATFORM "$preset"
	q LIBC "$libc"
	q LIBC_MIN "$libc_min"
	q SONAMES "$(printf '%s\n' $external | tr '\n' ' ' | sed 's/ $//')"
	q PACKAGES "$(cut -d' ' -f1 "$pairs" | grep -v -x -- - | sort -u | tr '\n' ' ' | sed 's/ $//')"
	q LOADED_PACKAGES "$loaded"
} >"$docs/REQUIREMENTS"

# 2b. License texts: every line of LICENSES/sources.list whose component the
# build uses. "Uses" means a build edge in build.ninja names a file under it.
used=$work/components.list
grep '^build ' "$build/build.ninja" |
	grep -o 'Source/ThirdParty/[A-Za-z0-9_.+-]*\(/Source/third_party/[A-Za-z0-9_.+-]*\)\{0,1\}' |
	sort -u >"$used"
listed=$work/listed.list
sed 's/#.*//' "$root/LICENSES/sources.list" | awk 'NF == 3 { print $1 }' | sort -u >"$listed"
missing=$(sed 's#^\(Source/ThirdParty/libwebrtc\)/Source$#\1#' "$used" | sort -u | comm -23 - "$listed")
[ -z "$missing" ] || die "the build uses bundled code with no line in LICENSES/sources.list: $missing"
sed 's/#.*//' "$root/LICENSES/sources.list" | while read -r comp file lname; do
	[ -n "$comp" ] || continue
	if [ "$comp" != - ] && ! grep -qx "$comp" "$used"; then
		continue
	fi
	[ -f "$src/$file" ] || die "LICENSES/sources.list: no $file in the checkout"
	cp "$src/$file" "$docs/LICENSES/$lname"
done
cp "$root/NOTICE.md" "$docs/NOTICE.md"

# 2c. BUILD-INFO.
engine_commit=$(git -C "$root" rev-parse HEAD 2>/dev/null || echo unknown)
if [ -n "$(git -C "$root" status --porcelain 2>/dev/null)" ]; then
	engine_commit="$engine_commit (with local changes)"
fi
{
	echo "# What this webkit-engine SDK was built from (shell syntax)."
	q NAME "$name"
	q PLATFORM "$preset"
	q WPE_VERSION "$wpe_version"
	q WEBKIT_REPO "$WEBKIT_REPO"
	q WEBKIT_COMMIT "$WEBKIT_COMMIT"
	q WEBKIT_COMMIT_DATE "$WEBKIT_COMMIT_DATE"
	q ENGINE_REPO https://github.com/webkit-on-gnustep/webkit-engine
	q ENGINE_COMMIT "$engine_commit"
	q PATCHES "$(cd "$root/patches" && ls ./*.patch 2>/dev/null | sed 's#^\./##' | tr '\n' ' ' | sed 's/ $//')"
	q IMAGE "${IMAGE:-}"
	q COMPILER "$("$CXX" --version | head -1)"
	q CMAKE_OPTIONS_CKSUM "$(cksum <"$tdir/cmake.options" | cut -d' ' -f1)"
	q CONFIGURE_PREFIX "$placeholder"
	q STRIPPED yes
	q BUILT "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} >"$docs/BUILD-INFO"

# 3. MANIFEST, then pack.
(cd "$sdk" && find . \( -type f -o -type l \) ! -name MANIFEST | sed 's#^\./##' | sort) >"$sdk/MANIFEST"

tarball=$archives/$name.tar.zst
[ -e "$tarball" ] && die "$tarball already exists"
say "packing $tarball"
set -- --owner=0 --group=0 --numeric-owner --sort=name
tar --version 2>/dev/null | grep -q 'GNU tar' || set --
tar -C "$run" "$@" -cf - "$name" | zstd -q -T0 -12 -o "$tarball"
(cd "$archives" && sha256sum "$name.tar.zst" >"$name.tar.zst.sha256")
for f in BUILD-INFO REQUIREMENTS RUNTIME-DEPENDS; do
	cp "$docs/$f" "$archives/$name.$f"
done
# The newest archive for this preset, for gmake and CI.
ln -sfn "$name.tar.zst" "$archives/webkit-engine-$preset-latest.tar.zst"

say "done: $tarball ($(du -h "$tarball" | cut -f1), $(du -sh "$sdk" | cut -f1) unpacked)"
say "$(wc -l <"$elfs" | tr -d ' ') ELF files; $libc $libc_min or newer; $(printf '%s\n' $external | grep -c .) system libraries; $(ls "$docs/LICENSES" | wc -l | tr -d ' ') license texts"
