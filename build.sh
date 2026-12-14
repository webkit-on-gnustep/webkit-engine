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
#   sdk [--target T]          package the built engine into out/sdk/T/latest/
#   check [--target T] [--installed] [SDK.tar.zst]
#                             unpack the SDK (default: the latest) and check it
#   deps     install what's missing for this OS (later stage)
#
# Environment: WEBKIT_SRC=/path uses an existing WebKit checkout;
# BUILD_DIR=/path builds somewhere other than out/build/<target>.

set -eu

root=$(cd "$(dirname "$0")" && pwd)
usage() { sed -n '8,21s/^# \{0,1\}//p' "$root/build.sh"; }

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
sdk)
	target=
	while [ $# -gt 0 ]; do
		case $1 in
		--target) target=${2:?--target needs a name}; shift 2 ;;
		*) echo "build.sh: unknown option '$1'" >&2; usage; exit 2 ;;
		esac
	done
	pick_target
	exec "$root/scripts/package-sdk.sh" "$target" ;;
check)
	target= installed= tarball=
	while [ $# -gt 0 ]; do
		case $1 in
		--target) target=${2:?--target needs a name}; shift 2 ;;
		--installed) installed=--installed; shift ;;
		-*) echo "build.sh: unknown option '$1'" >&2; usage; exit 2 ;;
		*) tarball=$1; shift ;;
		esac
	done
	if [ -z "$tarball" ]; then
		pick_target
		tarball=$root/out/sdk/$target/latest/webkit-engine-sdk-$target.tar.zst
		[ -f "$tarball" ] || { echo "build.sh: no SDK for $target yet (run ./build.sh sdk)" >&2; exit 2; }
	fi
	exec "$root/scripts/check-sdk.sh" $installed "$tarball" ;;
deps)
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
