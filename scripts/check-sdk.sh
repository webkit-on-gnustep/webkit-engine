#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# check-sdk.sh [--installed] <sdk .tar.zst>: unpack an engine SDK into a new
# directory and check it. Called by utils/build-script --archive; CI also runs
# each SDK on plain containers of several distributions (test-distros.yml).
# See docs/SDK.md.
#
# Checks:
#   layout      one top folder holding Libraries/, Headers/, Documentation/
#               and MANIFEST, and nothing else
#   contents    the engine library, its helper processes, the injected
#               bundle, the inspector resources, headers, pkg-config files,
#               BUILD-INFO, REQUIREMENTS, NOTICE.md, license texts
#   manifest    MANIFEST lists exactly the files in the SDK
#   no extras   no static or libtool libraries; every RUNPATH entry is
#               relative to $ORIGIN (the helpers' $ORIGIN/.., and with a
#               bundled runtime the paths to it), never an absolute path
#   libraries   every library and program finds every library it needs (ldd;
#               by name for an SDK for another system)
#   pkg-config  each .pc file names only the configure placeholder, which
#               gmake install replaces
#   paths       no text file names the build machine's directories
# With --installed, also: every package in RUNTIME-DEPENDS is installed.
#
# Needs: tar, zstd, readelf (binutils), and ldd for an SDK for this system. Unpacks into $CHECK_DIR or a new
# directory under ${TMPDIR:-/tmp}; nothing is deleted.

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
for t in tar zstd readelf; do
	command -v "$t" >/dev/null 2>&1 || die "needs $t"
done

export LANG=C.UTF-8 LC_ALL=C.UTF-8
if [ -n "${CHECK_DIR:-}" ]; then
	unpack=$CHECK_DIR
	[ -e "$unpack" ] && die "$unpack already exists"
	mkdir -p "$unpack"
else
	unpack=$(mktemp -d "${TMPDIR:-/tmp}/webkit-engine-check.XXXXXX")
fi
zstd -dc <"$tarball" | tar -C "$unpack" -xf -
top=$(ls -A "$unpack")
[ "$(printf '%s\n' "$top" | grep -c .)" = 1 ] || die "the archive should hold one folder, not: $top"
sdk=$unpack/$top
echo "check: unpacked $(basename "$tarball") into $sdk"

lib=$sdk/Libraries
pkglib=$lib/wpe-webkit-2.0
docs=$sdk/Documentation
failed=0
ok()   { echo "  ok    $*"; }
fail() { echo "  FAIL  $*"; failed=$((failed + 1)); }

# layout
odd=$(cd "$sdk" && ls -A | grep -v -x -e Libraries -e Headers -e Documentation -e MANIFEST || true)
if [ -z "$odd" ]; then ok "layout"; else fail "layout: unexpected $(echo "$odd" | tr '\n' ' ')"; fi

# contents
has() {	# has <description> <path glob>
	set -- "$1" $2
	d=$1; shift
	if [ -e "$1" ]; then ok "$d"; else fail "$d: missing"; fi
}
has "libWPEWebKit"            "$lib/libWPEWebKit-*.so.*"
has "WPEWebProcess"           "$pkglib/WPEWebProcess"
has "WPENetworkProcess"       "$pkglib/WPENetworkProcess"
has "injected bundle"         "$pkglib/injected-bundle/libWPEInjectedBundle.so"
has "inspector resources"     "$pkglib/inspector.gresource"
has "headers"                 "$sdk/Headers/wpe-webkit-*"
has "pkg-config files"        "$lib/pkgconfig/wpe-webkit-*.pc"
for f in BUILD-INFO REQUIREMENTS RUNTIME-DEPENDS NOTICE.md; do
	if [ -s "$docs/$f" ]; then ok "$f"; else fail "$f: missing"; fi
done
n=$(ls "$docs/LICENSES" 2>/dev/null | wc -l | tr -d ' ')
if [ "$n" -gt 0 ]; then ok "$n license texts"; else fail "license texts: missing"; fi

# manifest
actual=$(cd "$sdk" && find . \( -type f -o -type l \) ! -name MANIFEST | sed 's#^\./##' | sort)
if [ -f "$sdk/MANIFEST" ] && [ "$actual" = "$(cat "$sdk/MANIFEST")" ]; then
	ok "MANIFEST lists all $(printf '%s\n' "$actual" | grep -c .) files"
else
	fail "MANIFEST doesn't match the files"
fi

# no extras
extra=$(find "$sdk" -name '*.a' -o -name '*.la')
if [ -z "$extra" ]; then ok "no static or libtool libraries"; else fail "static/libtool: $extra"; fi

elfs=$(find "$sdk" -type f | while IFS= read -r f; do
	if readelf -h "$f" >/dev/null 2>&1; then printf '%s\n' "$f"; fi; done)
nelf=$(printf '%s\n' "$elfs" | grep -c . || true)
badrp=$(printf '%s\n' "$elfs" | while IFS= read -r f; do
	[ -n "$f" ] || continue
	rp=$(readelf -dW "$f" | sed -n 's/.*(R\(UN\)\{0,1\}PATH).*\[\(.*\)\]$/\2/p')
	[ -n "$rp" ] || continue
	for e in $(printf '%s' "$rp" | tr ':' ' '); do
		case $e in
		('$ORIGIN'|'$ORIGIN'/*) ;;
		(*) printf '%s (%s) ' "${f#"$sdk"/}" "$rp"; break ;;
		esac
	done
done)
if [ -z "$badrp" ]; then ok "every RUNPATH is relative to \$ORIGIN ($nelf ELF files)"; else fail "RPATH/RUNPATH not relative to \$ORIGIN: $badrp"; fi
norp=$(for p in WPEWebProcess WPENetworkProcess; do
	readelf -dW "$pkglib/$p" 2>/dev/null | grep -Eq '\(R(UN)?PATH\).*\$ORIGIN/\.\.' || printf '%s ' "$p"; done)
if [ -z "$norp" ]; then
	ok "helpers find the library next to them"
else
	fail "no \$ORIGIN/.. RPATH/RUNPATH on: $norp"
	for p in $norp; do
		echo "        $p: $(readelf -dW "$pkglib/$p" 2>/dev/null | grep -E 'NEEDED|PATH' | sed 's/^ *0x[0-9a-f]* *//' | tr -s ' ' | tr '\n' ';')"
	done
fi

# libraries: the SDK's own Libraries/ stands in for the domain's. An SDK for
# another system (FreeBSD's, checked on the Linux machine that built it)
# can't be loaded here: there every NEEDED library must be one the SDK
# carries or one its REQUIREMENTS leave to the OS.
sdk_libc=$(sed -n "s/^LIBC='\(.*\)'$/\1/p" "$docs/REQUIREMENTS")
case $sdk_libc-$(uname -s) in
glibc-Linux|freebsd-FreeBSD|freebsd-NextBSD) native=1 ;;
*) native= ;;
esac
if [ -z "$native" ]; then
	carried=$(find "$sdk" \( -type f -o -type l \) -name '*.so*' -exec basename {} \; | sort -u)
	os_libs=$(sed -n "s/^SONAMES='\(.*\)'$/\1/p" "$docs/REQUIREMENTS" | tr ' ' '\n')
	nf=$(printf '%s\n' "$elfs" | while IFS= read -r f; do
		[ -n "$f" ] || continue
		readelf -dW "$f" | sed -n 's/.*(NEEDED).*\[\(.*\)\]$/\1/p' | while IFS= read -r n; do
			printf '%s\n%s\n' "$carried" "$os_libs" | grep -qx "$n" || echo "${f#"$sdk"/}: $n"
		done
	done)
	how="by name, for $sdk_libc"
else
	command -v ldd >/dev/null 2>&1 || die "needs ldd"
	nf=$(printf '%s\n' "$elfs" | while IFS= read -r f; do
		[ -n "$f" ] || continue
		LD_LIBRARY_PATH=$lib ldd "$f" 2>&1 | grep 'not found' | sed "s#^#${f#"$sdk"/}: #"
	done)
	how=ldd
fi
if [ -z "$nf" ]; then ok "every library found ($nelf ELF files, $how)"; else fail "libraries not found:"; echo "$nf" | sort -u | sed 's/^/        /'; fi

# pkg-config: every absolute path is the placeholder gmake install replaces.
prefix=$(sed -n "s/^CONFIGURE_PREFIX='\(.*\)'$/\1/p" "$docs/BUILD-INFO")
for pc in "$lib"/pkgconfig/*.pc; do
	[ -f "$pc" ] || continue
	other=$(grep -o '=/[^ ]*' "$pc" | sed 's/^=//' | grep -v "^$prefix\(/\|$\)" || true)
	if [ -z "$other" ]; then ok "$(basename "$pc")"; else fail "$(basename "$pc"): $other isn't under $prefix"; fi
done

# paths
leak=$(grep -rIl -e '/out/obj/' -e '/out/build/' -e '/src/WebKit/' "$sdk" 2>/dev/null || true)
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
