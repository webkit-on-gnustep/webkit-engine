#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# fetch-runtime.sh <target>: for a target whose target.env names a
# RUNTIME_PRESET, download webkit-runtime's published sysroot (SYSROOT_NAME)
# and runtime, check them, unpack the runtime into the sysroot, and write a
# CMake toolchain file and a shell environment for scripts/configure.sh.
#
# Everything goes in $OUTROOT/toolchains/<target>/<sysroot sha>-<runtime sha>/
# (a new folder when either changes; nothing is deleted), with a "current"
# link to it. The download is unpacked once per pair; the toolchain file and
# environment are written on every run, so a change here reaches them.
# Prints that folder.
#
# The toolchain: clang for TRIPLE against the sysroot; C++ with the runtime's
# static, hermetic libc++; lld; pkg-config over the sysroot (the OS's
# libraries) and /opt/webkit-runtime in it (the runtime's). The runtime's
# static archives and libc++ are linked hidden (--exclude-libs naming each
# one: ALL would also hide JavaScriptCore's API, which WebKit links in from
# its own archives). glib-compile-resources is this machine's: the runtime's
# is built for the target. EGL_NO_X11 (and Mesa's MESA_EGL_NO_X11_HEADERS) is
# defined everywhere: the sysroot's 2015 eglplatform.h includes X11 on Unix
# unless told not to (newer ones only when asked), and X11's "Success" macro
# breaks WTF. The engine never uses X11 through EGL. Static libraries that
# WebKit's own Find modules pick up without their dependencies (libwebp needs
# libsharpyuv) are added to every link from the runtime; lld only takes an
# archive member something needs, so other links are unaffected.
# libatomic is linked statically from the sysroot (see below).

set -eu

die() { echo "fetch-runtime: $*" >&2; exit 1; }
say() { echo "fetch-runtime: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
target=${1:?usage: fetch-runtime.sh <target>}
tdir=$root/targets/$target
# shellcheck disable=SC1090
. "$tdir/target.env"
: "${RUNTIME_PRESET:?targets/$target/target.env names no RUNTIME_PRESET}"
: "${SYSROOT_NAME:?} ${TRIPLE:?}"
for t in curl zstd tar sha256sum; do
	command -v "$t" >/dev/null 2>&1 || die "needs $t"
done
gcr=$(command -v glib-compile-resources) || die "needs glib-compile-resources on this machine (libglib2.0-dev-bin)"
case $TRIPLE in x86_64-*) cpu=x86_64 ;; aarch64-*) cpu=aarch64 ;; *) die "unknown TRIPLE $TRIPLE" ;; esac

out=${OUTROOT:-$root/out}
base=${RUNTIME_RELEASES:-https://github.com/webkit-on-gnustep/webkit-runtime/releases/download}
dl=$out/downloads
mkdir -p "$dl"

# fetch <tag> <file>: download <file> and its .sha256 from release <tag> and
# check them; prints the checksum.
fetch() {
	curl -fsSL -o "$dl/$2.sha256.new" "$base/$1/$2.sha256" || die "download failed: $base/$1/$2.sha256"
	want=$(cut -d' ' -f1 <"$dl/$2.sha256.new")
	if [ ! -f "$dl/$2" ] || [ "$(sha256sum "$dl/$2" | cut -d' ' -f1)" != "$want" ]; then
		say "downloading $2"
		curl -fsSL -o "$dl/$2.part" "$base/$1/$2" || die "download failed: $base/$1/$2"
		[ "$(sha256sum "$dl/$2.part" | cut -d' ' -f1)" = "$want" ] || die "$2 doesn't match its .sha256"
		mv "$dl/$2.part" "$dl/$2"
	fi
	mv "$dl/$2.sha256.new" "$dl/$2.sha256"
	echo "$want"
}
ssum=$(fetch sysroots "sysroot-$SYSROOT_NAME.tar.zst")
rsum=$(fetch runtime "runtime-$RUNTIME_PRESET.tar.zst")

prefix=/opt/webkit-runtime
tcs=$out/toolchains/$target
dir=$tcs/$(echo "$ssum" | cut -c1-12)-$(echo "$rsum" | cut -c1-12)
if [ -d "$dir/sysroot$prefix/lib" ] && [ -f "$dir/libcxx/lib/libc++.a" ]; then
	say "using $dir"
else
	say "unpacking into $dir"
	tmp=$tcs/.unpack-$$
	mkdir -p "$tmp/sysroot"
	zstd -dc <"$dl/sysroot-$SYSROOT_NAME.tar.zst" | tar -C "$tmp/sysroot" -xf -
	zstd -dc <"$dl/runtime-$RUNTIME_PRESET.tar.zst" | tar -C "$tmp" -xf -
	[ -d "$tmp/opt/webkit-runtime/lib" ] && [ -f "$tmp/libcxx/lib/libc++.a" ] && [ -f "$tmp/RUNTIME-INFO" ] ||
		die "the runtime archive isn't what it should be"
	mkdir -p "$tmp/sysroot/opt"
	mv "$tmp/opt/webkit-runtime" "$tmp/sysroot$prefix"
	rmdir "$tmp/opt"
	mv "$tmp" "$dir"
fi

sysroot=$dir/sysroot
libcxx=$dir/libcxx
hidden=$( (cd "$sysroot$prefix/lib" && ls ./*.a) | sed 's|^\./||' | tr '\n' ':')libc++.a
pcdirs="$sysroot$prefix/lib/pkgconfig:$sysroot$prefix/share/pkgconfig"
defs="-DEGL_NO_X11 -DMESA_EGL_NO_X11_HEADERS"
static=$dir/static-libs
mkdir -p "$static"
case ${OS:-linux} in
linux)
	system=Linux
	pcdirs="$pcdirs:$sysroot/usr/lib/$TRIPLE/pkgconfig:$sysroot/usr/share/pkgconfig:$sysroot/usr/lib/pkgconfig"
	# libatomic (WebKit needs it for 16-byte compare-and-swap): the sysroot's
	# static one, hidden, so the engine doesn't need libatomic.so.1 from the
	# OS, which many distributions don't install. A folder holding only the
	# .a makes -latomic pick it.
	atomic=$(ls "$sysroot"/usr/lib/gcc/"$TRIPLE"/*/libatomic.a 2>/dev/null | tail -1)
	[ -n "$atomic" ] || die "no libatomic.a in the sysroot (libgcc-*-dev)"
	ln -sfn "$atomic" "$static/libatomic.a"
	ld="-fuse-ld=lld -L$static -L$libcxx/lib -Wl,--exclude-libs=$hidden:libatomic.a"
	;;
freebsd)
	# FreeBSD: .pc files in libdata, and the OS libraries from packages
	# (Mesa, Fontconfig, ...) under /usr/local, searched last as /usr is on
	# Linux.
	system=FreeBSD
	pcdirs="$pcdirs:$sysroot/usr/libdata/pkgconfig:$sysroot/usr/local/libdata/pkgconfig"
	defs="$defs -idirafter $sysroot/usr/local/include"
	ld="-fuse-ld=lld -L$static -L$libcxx/lib -L$sysroot/usr/local/lib -Wl,-rpath-link,$sysroot/usr/local/lib -Wl,--exclude-libs=$hidden"
	;;
*) die "unknown OS $OS" ;;
esac

cat >"$dir/toolchain.cmake" <<EOF
# Written by scripts/fetch-runtime.sh for $target.
# sysroot-$SYSROOT_NAME $ssum
# runtime-$RUNTIME_PRESET $rsum
set(CMAKE_SYSTEM_NAME $system)
set(CMAKE_SYSTEM_PROCESSOR $cpu)
set(CMAKE_SYSROOT "$sysroot")
set(CMAKE_C_COMPILER clang)
set(CMAKE_CXX_COMPILER clang++)
set(CMAKE_C_COMPILER_TARGET $TRIPLE)
set(CMAKE_CXX_COMPILER_TARGET $TRIPLE)
set(CMAKE_ASM_COMPILER_TARGET $TRIPLE)
set(CMAKE_AR llvm-ar)
set(CMAKE_RANLIB llvm-ranlib)
set(CMAKE_C_FLAGS_INIT "$defs")
set(CMAKE_CXX_FLAGS_INIT "$defs -nostdinc++ -isystem $libcxx/include/c++/v1")
set(CMAKE_EXE_LINKER_FLAGS_INIT "$ld -stdlib=libc++")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "$ld -stdlib=libc++")
set(CMAKE_MODULE_LINKER_FLAGS_INIT "$ld -stdlib=libc++")
set(CMAKE_FIND_ROOT_PATH "$sysroot$prefix" "$sysroot")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
set(CMAKE_C_STANDARD_LIBRARIES "-L$sysroot$prefix/lib -lsharpyuv")
set(CMAKE_CXX_STANDARD_LIBRARIES "-L$sysroot$prefix/lib -lsharpyuv")
set(GLIB_COMPILE_RESOURCES_EXECUTABLE "$gcr" CACHE FILEPATH "this machine's glib-compile-resources")
EOF
cat >"$dir/env" <<EOF
# Written by scripts/fetch-runtime.sh for $target; sourced by configure.sh.
PKG_CONFIG_SYSROOT_DIR='$sysroot'
PKG_CONFIG_LIBDIR='$pcdirs'
export PKG_CONFIG_SYSROOT_DIR PKG_CONFIG_LIBDIR
EOF
ln -sfn "$(basename "$dir")" "$tcs/current"
echo "$dir"
