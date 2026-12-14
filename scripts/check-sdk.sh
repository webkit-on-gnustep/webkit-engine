#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# check-sdk.sh [--installed] <sdk .tar.zst>: unpack an engine SDK into a new
# directory and check it. Called by ./build.sh check; CI also runs it on
# plain Devuan 6 and Debian 13 systems. See docs/SDK.md.
#
# Checks:
#   layout      everything is under System/Library/{Libraries, Headers,
#               Application Support, Documentation/webkit-engine}
#   contents    the engine library, its helper processes, headers, pkg-config
#               files, BUILD-INFO, RUNTIME-DEPENDS, NOTICE.md, license texts
#   no extras   no static or libtool libraries, no RPATH/RUNPATH
#   libraries   every library and program finds every library it needs (ldd)
#   pkg-config  each .pc file's libdir and includedir exist in the SDK
#   paths       no text file names the build machine's directories
# With --installed, also: every package in RUNTIME-DEPENDS is installed.
#
# Needs: tar, zstd, readelf (binutils), ldd. Unpacks into
# $CHECK_DIR or a new directory under ${TMPDIR:-/tmp}; nothing is deleted.

set -eu

die() { echo "check: $*" >&2; exit 2; }

installed=
while [ $# -gt 0 ]; do
	case $1 in
	--installed) installed=1; shift ;;
	-*) die "unknown option $1" ;;
	*) break ;;
	esac
done
tarball=${1:?usage: check-sdk.sh [--installed] <sdk .tar.zst>}
[ -f "$tarball" ] || die "no $tarball"
for t in tar zstd readelf ldd; do
	command -v "$t" >/dev/null 2>&1 || die "needs $t"
done

export LANG=C.UTF-8 LC_ALL=C.UTF-8
if [ -n "${CHECK_DIR:-}" ]; then
	sdk=$CHECK_DIR
	[ -e "$sdk" ] && die "$sdk already exists"
	mkdir -p "$sdk"
else
	sdk=$(mktemp -d "${TMPDIR:-/tmp}/webkit-engine-check.XXXXXX")
fi
zstd -dc "$tarball" | tar -C "$sdk" -xf -
echo "check: unpacked $(basename "$tarball") into $sdk"

lib=$sdk/System/Library/Libraries
docs=$sdk/System/Library/Documentation/webkit-engine
failed=0
ok()   { echo "  ok    $*"; }
fail() { echo "  FAIL  $*"; failed=$((failed + 1)); }

# layout
odd=$(cd "$sdk" && find . -mindepth 1 | sed 's#^\./##' | grep -v \
	-e '^System$' -e '^System/Library$' \
	-e '^System/Library/Libraries\(/\|$\)' \
	-e '^System/Library/Headers\(/\|$\)' \
	-e '^System/Library/Application Support\(/\|$\)' \
	-e '^System/Library/Documentation$' \
	-e '^System/Library/Documentation/webkit-engine\(/\|$\)' || true)
if [ -z "$odd" ]; then ok "layout"; else fail "layout: unexpected $(echo "$odd" | head -5 | tr '\n' ' ')"; fi

# contents
has() {	# has <description> <find arguments...>
	d=$1; shift
	if [ -n "$(find "$sdk/System" "$@" 2>/dev/null | head -1)" ]; then ok "$d"; else fail "$d: missing"; fi
}
has "libWPEWebKit"            -path "$lib/libWPEWebKit-*.so.*"
has "libWPEPlatform"          -path "$lib/libWPEPlatform-*.so.*"
has "WPEWebProcess"           -path "$lib/*/WPEWebProcess" -type f
has "WPENetworkProcess"       -path "$lib/*/WPENetworkProcess" -type f
has "headers"                 -path "$sdk/System/Library/Headers/wpe-webkit-*" -type d
has "pkg-config files"        -path "$lib/pkgconfig/wpe-webkit-*.pc"
for f in BUILD-INFO RUNTIME-DEPENDS NOTICE.md; do
	if [ -s "$docs/$f" ]; then ok "$f"; else fail "$f: missing"; fi
done
n=$(ls "$docs/LICENSES" 2>/dev/null | wc -l | tr -d ' ')
if [ "$n" -gt 0 ]; then ok "$n license texts"; else fail "license texts: missing"; fi

# no extras
extra=$(find "$sdk" -name '*.a' -o -name '*.la')
if [ -z "$extra" ]; then ok "no static or libtool libraries"; else fail "static/libtool: $extra"; fi

elfs=$(find "$sdk" -type f | while IFS= read -r f; do
	readelf -h "$f" >/dev/null 2>&1 && printf '%s\n' "$f"; done)
nelf=$(printf '%s\n' "$elfs" | grep -c . || true)
rp=$(printf '%s\n' "$elfs" | while IFS= read -r f; do
	readelf -dW "$f" | grep -q '(R\(UN\)\{0,1\}PATH)' && printf '%s ' "${f#"$sdk"/}"; done)
if [ -z "$rp" ]; then ok "no RPATH/RUNPATH in $nelf ELF files"; else fail "RPATH/RUNPATH in $rp"; fi

# libraries: the SDK's own directory stands in for ld.so.conf on an install.
nf=$(printf '%s\n' "$elfs" | while IFS= read -r f; do
	LD_LIBRARY_PATH=$lib ldd "$f" 2>&1 | grep 'not found' | sed "s#^#${f#"$sdk"/}: #"
done)
if [ -z "$nf" ]; then ok "every library found ($nelf ELF files)"; else fail "libraries not found:"; echo "$nf" | sort -u | sed 's/^/        /'; fi

# pkg-config
for pc in "$lib"/pkgconfig/*.pc; do
	[ -f "$pc" ] || continue
	prefix=$(sed -n 's/^prefix=//p' "$pc")
	bad=
	for var in libdir includedir; do
		v=$(sed -n "s/^$var=//p" "$pc" | sed "s#\${prefix}#$prefix#; s#\${exec_prefix}#$prefix#")
		[ -n "$v" ] || continue
		[ -d "$sdk$v" ] || bad="$bad $var=$v"
	done
	if [ -z "$bad" ]; then ok "$(basename "$pc")"; else fail "$(basename "$pc"):$bad isn't in the SDK"; fi
done

# paths
leak=$(grep -rIl -e '/out/build/' -e '/src/WebKit/' "$sdk" 2>/dev/null || true)
if [ -z "$leak" ]; then ok "no build paths in text files"; else fail "build paths in: $leak"; fi

# installed packages
if [ -n "$installed" ]; then
	command -v dpkg-query >/dev/null 2>&1 || die "--installed needs dpkg-query"
	pkgs=$(sed 's/#.*//' "$docs/RUNTIME-DEPENDS" | awk 'NF { print $1 }')
	miss=
	for p in $pkgs; do
		dpkg-query -W -f='${Status}\n' "$p" 2>/dev/null | grep -q 'install ok installed' || miss="$miss $p"
	done
	if [ -z "$miss" ]; then ok "$(echo "$pkgs" | wc -l | tr -d ' ') RUNTIME-DEPENDS packages installed"; else fail "not installed:$miss"; fi
fi

if [ "$failed" -gt 0 ]; then
	echo "check: $failed check(s) failed"
	exit 1
fi
echo "check: all passed"
