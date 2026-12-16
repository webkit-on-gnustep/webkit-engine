#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# test-relocation.sh <sdk .tar.zst>: show the engine runs from wherever it's
# put. Unpacks the SDK into two unrelated new directories, builds
# tests/load-page.c against the first, and runs it against each: a page must
# load, and the helper processes it started must come from that same copy.
# Then tests/render-page.c, from the first copy: a frame of a page must
# arrive the way an application that draws it receives one (WebKit.framework's
# WebView), showing the page's colour.
# The configure prefix (/__webkit_engine__) doesn't exist, so nothing can
# fall back to it unnoticed.
#
# LOAD_URL=<url> also loads that page from the first copy (see the end).
#
# Needs: a C compiler (cc or clang), pkg-config, tar, zstd, and the
# headers of what the SDK leaves to the OS: GLib for an SDK without a
# bundled runtime; xkbcommon (libxkbcommon-dev) for every SDK.
# Runs in the build image. Unpacks under $TMPDIR; nothing is deleted.

set -eu

die() { echo "relocation: $*" >&2; exit 2; }

root=$(cd "$(dirname "$0")/.." && pwd)
tarball=${1:?usage: test-relocation.sh <sdk .tar.zst>}
[ -f "$tarball" ] || die "no $tarball"
cc=${CC:-cc}
command -v "$cc" >/dev/null 2>&1 || cc=clang
for t in "$cc" pkg-config tar zstd; do
	command -v "$t" >/dev/null 2>&1 || die "needs $t"
done
[ ! -e /__webkit_engine__ ] || die "/__webkit_engine__ exists here; the test needs it not to"

unpack() {	# unpack <parent>: unpack into it, print the SDK folder
	mkdir -p "$1"
	zstd -dc <"$tarball" | tar -C "$1" -xf -
	printf '%s/%s\n' "$1" "$(ls -A "$1")"
}
base=$(mktemp -d "${TMPDIR:-/tmp}/webkit-engine-reloc.XXXXXX")
# The second place has a space in it, as a domain folder can.
a=$(unpack "$base/first")
b=$(unpack "$base/some where/else")

# Build against the first copy: its .pc files with the placeholder replaced.
pcdir=$base/pkgconfig
mkdir -p "$pcdir"
for pc in "$a"/Libraries/pkgconfig/*.pc; do
	sed -e "s#/__webkit_engine__/Libraries#$a/Libraries#g" \
	    -e "s#/__webkit_engine__/Headers#$a/Headers#g" \
	    -e "s#/__webkit_engine__#$a#g" "$pc" >"$pcdir/$(basename "$pc")"
done
modules=$(cd "$pcdir" && ls wpe-webkit-*.pc wpe-platform-[0-9]*.pc wpe-platform-headless-*.pc | sed 's/\.pc$//' | tr '\n' ' ')
# shellcheck disable=SC2086
flags=$(PKG_CONFIG_PATH=$pcdir pkg-config --cflags --libs $modules) ||
	die "pkg-config can't resolve: $modules"
# shellcheck disable=SC2086
"$cc" -o "$base/load-page" "$root/tests/load-page.c" $flags
# shellcheck disable=SC2086
"$cc" -o "$base/render-page" "$root/tests/render-page.c" $flags

failed=0
for copy in "$a" "$b"; do
	echo "relocation: running from $copy"
	# An engine with a bundled runtime: the program's own GLib must be that
	# copy's too (LD_LIBRARY_PATH comes before the RUNPATH it was linked with).
	ldpath=$copy/Libraries
	[ -d "$copy/Libraries/wpe-webkit-2.0/runtime" ] && ldpath=$ldpath:$copy/Libraries/wpe-webkit-2.0/runtime
	out=$(LD_LIBRARY_PATH=$ldpath "$base/load-page" 2>&1) || true
	printf '%s\n' "$out" | sed 's/^/  /'
	if ! printf '%s\n' "$out" | grep -qx 'load-page: ok'; then
		echo "relocation: FAIL: no page loaded from $copy"
		failed=1
		# Once: run it again with tests/crash-report.c preloaded, which
		# prints each crashing process's stack as library + offset, and name
		# the functions with llvm-symbolizer and the build's unstripped
		# libraries (OBJROOT, set by utils/build-script) where there are any.
		if [ -z "${debugged:-}" ] && "$cc" -shared -fPIC -o "$base/crash-report.so" \
		    "$root/tests/crash-report.c" 2>/dev/null; then
			debugged=1
			echo "relocation: running it again to see where it stops"
			LD_PRELOAD=$base/crash-report.so LD_LIBRARY_PATH=$ldpath "$base/load-page" 2>&1 |
				grep '^crash-report: ' >"$base/crash.txt" || true
			sym=$(command -v llvm-symbolizer || true)
			while read -r _ pid lib off; do
				fn=
				case $lib in
				signal) echo "  process $pid: signal $off"; continue ;;
				*/*) obj=${OBJROOT:-/nonexistent}/lib/$(basename "$lib")
				     [ -f "$obj" ] || obj=$(readlink -f "$lib")
				     [ -n "$sym" ] && fn=$("$sym" --obj="$obj" -f -C --no-inlines "$off" 2>/dev/null | head -1) ;;
				esac
				echo "  process $pid: $(basename "$lib") $off ${fn:-}"
			done <"$base/crash.txt"
		fi
		continue
	fi
	helpers=$(printf '%s\n' "$out" | sed -n 's/^load-page: helper //p')
	if [ -z "$helpers" ]; then
		echo "relocation: FAIL: no helper processes seen"
		failed=1
	fi
	printf '%s\n' "$helpers" | while IFS= read -r h; do
		[ -n "$h" ] || continue
		case $h in
		"$copy"/Libraries/wpe-webkit-2.0/*) ;;
		*) echo "relocation: FAIL: helper $h isn't from $copy"; exit 1 ;;
		esac
	done || failed=1
done
[ "$failed" = 0 ] || exit 1
echo "relocation: the engine ran from both places"

ldpath=$a/Libraries
[ -d "$a/Libraries/wpe-webkit-2.0/runtime" ] && ldpath=$ldpath:$a/Libraries/wpe-webkit-2.0/runtime
out=$(LD_LIBRARY_PATH=$ldpath "$base/render-page" 2>&1) || true
printf '%s\n' "$out" | grep '^render-page: ' | sed 's/^/  /'
printf '%s\n' "$out" | grep -q '^render-page: .*; ok$' || { echo "relocation: FAIL: no frame of the page"; exit 1; }
echo "relocation: a frame of the page arrived, in its colour"

# LOAD_URL: also load a real page from the first copy, over the network.
# With an https URL that checks TLS and this system's CA certificates.
if [ -n "${LOAD_URL:-}" ]; then
	ldpath=$a/Libraries
	[ -d "$a/Libraries/wpe-webkit-2.0/runtime" ] && ldpath=$ldpath:$a/Libraries/wpe-webkit-2.0/runtime
	echo "relocation: loading $LOAD_URL"
	out=$(LD_LIBRARY_PATH=$ldpath "$base/load-page" "$LOAD_URL" 2>&1) || true
	printf '%s\n' "$out" | sed 's/^/  /'
	printf '%s\n' "$out" | grep -qx 'load-page: ok' || { echo "relocation: FAIL: $LOAD_URL didn't load"; exit 1; }
	echo "relocation: $LOAD_URL loaded"
fi
