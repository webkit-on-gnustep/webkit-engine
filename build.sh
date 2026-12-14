#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# build.sh: the one entry point for building the engine, the same on your
# machine and in CI. See docs/BUILDING.md.
#
# Usage: ./build.sh <step> [options]
#   fetch                     check out the pinned WebKit commit into src/WebKit
#   build [--target T] [--minutes N]
#                             apply patches/, configure, compile into out/build/T
#   deps     install what's missing for this OS (later stage)
#   sdk      package the engine SDK into out/ (later stage)
#   check    check the SDK (later stage)
#
# Environment: WEBKIT_SRC=/path uses an existing WebKit checkout;
# BUILD_DIR=/path builds somewhere other than out/build/<target>.

set -eu

root=$(cd "$(dirname "$0")" && pwd)
usage() { sed -n '8,18s/^# \{0,1\}//p' "$root/build.sh"; }

# The target: --target, or the only one in targets/.
pick_target() {
	if [ -n "$target" ]; then
		[ -f "$root/targets/$target/cmake.options" ] || {
			echo "build.sh: no target '$target' (see targets/)" >&2; exit 2; }
		return
	fi
	set -- "$root"/targets/*/cmake.options
	if [ $# -ne 1 ]; then
		echo "build.sh: more than one target; pick one with --target" >&2; exit 2
	fi
	target=$(basename "$(dirname "$1")")
}

step=${1:-}
[ $# -gt 0 ] && shift

case $step in
fetch)
	exec "$root/scripts/fetch-source.sh" "$@" ;;
build)
	target= minutes=
	while [ $# -gt 0 ]; do
		case $1 in
		--target) target=${2:?--target needs a name}; shift 2 ;;
		--minutes) minutes=${2:?--minutes needs a number}; shift 2 ;;
		*) echo "build.sh: unknown option '$1'" >&2; usage; exit 2 ;;
		esac
	done
	pick_target
	echo "build.sh: building $target" >&2
	"$root/scripts/apply-patches.sh"
	"$root/scripts/configure.sh" "$target"
	exec "$root/scripts/compile.sh" "$target" $minutes ;;
deps|sdk|check)
	echo "build.sh: '$step' isn't here yet; it arrives in a later stage (see docs/BUILDING.md)." >&2
	exit 2 ;;
-h|--help|help)
	usage ;;
"")
	usage
	exit 2 ;;
*)
	echo "build.sh: unknown step '$step'" >&2
	usage
	exit 2 ;;
esac
