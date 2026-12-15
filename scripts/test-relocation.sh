#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# test-relocation.sh <sdk .tar.zst>: show the engine runs from wherever it's
# put. Unpacks the SDK into two unrelated new directories, builds
# tests/load-page.c against the first, and runs it against each: a page must
# load, and the helper processes it started must come from that same copy.
# The configure prefix (/__webkit_engine__) doesn't exist, so nothing can
# fall back to it unnoticed.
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
modules=$(cd "$pcdir" && ls wpe-webkit-*.pc wpe-platform-headless-*.pc | sed 's/\.pc$//' | tr '\n' ' ')
# shellcheck disable=SC2086
flags=$(PKG_CONFIG_PATH=$pcdir pkg-config --cflags --libs $modules) ||
	die "pkg-config can't resolve: $modules"
# shellcheck disable=SC2086
"$cc" -o "$base/load-page" "$root/tests/load-page.c" $flags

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
		# Once, with gdb if there is one: run it again following every
		# process it starts, and print the backtraces of the one that stops
		# on a fatal signal. JavaScriptCore's own signals pass through.
		if [ -z "${debugged:-}" ] && command -v gdb >/dev/null 2>&1; then
			debugged=1
			echo "relocation: running it again under gdb"
			# The SDK's libraries are stripped. With a sysroot that doesn't
			# exist gdb looks for each library by name in solib-search-path:
			# the build's own unstripped ones first (OBJROOT, set by
			# utils/build-script), then the copy's and the system's.
			syms=$copy/Libraries/wpe-webkit-2.0/runtime:$copy/Libraries:/lib/$(uname -m)-linux-gnu:/usr/lib/$(uname -m)-linux-gnu
			[ -d "${OBJROOT:-}/lib" ] && syms=$OBJROOT/lib:$syms
			LD_LIBRARY_PATH=$ldpath gdb -q -batch -nx \
				-ex 'set sysroot /nonexistent' -ex "set solib-search-path $syms" \
				-ex 'set pagination off' -ex 'set detach-on-fork off' \
				-ex 'set follow-fork-mode parent' -ex 'set schedule-multiple on' \
				-ex 'handle SIGUSR1 SIGUSR2 SIGPIPE SIGCHLD SIG32 SIG33 SIG34 SIG35 SIGPWR SIGXCPU nostop noprint pass' \
				-ex run -ex 'info inferiors' -ex 'bt 40' -ex 'thread apply all bt 25' \
				--args "$base/load-page" 2>&1 | sed 's/^/  gdb: /' | head -300 || true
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
