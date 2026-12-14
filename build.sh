#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# build.sh: the one entry point for building the engine, the same on your
# machine and in CI. See docs/BUILDING.md.
#
# Usage: ./build.sh <step> [options]
#   fetch    check out the pinned WebKit commit into src/WebKit
#   deps     install what's missing for this OS (later stage)
#   build    apply patches, configure, compile (later stage)
#   sdk      package the engine SDK into out/ (later stage)
#   check    check the SDK (later stage)
#
# Environment: WEBKIT_SRC=/path uses an existing WebKit checkout for fetch.

set -eu

root=$(cd "$(dirname "$0")" && pwd)
usage() { sed -n '8,15s/^# \{0,1\}//p' "$root/build.sh"; }

step=${1:-}
[ $# -gt 0 ] && shift

case $step in
fetch)
	exec "$root/scripts/fetch-source.sh" "$@" ;;
deps|build|sdk|check)
	echo "build.sh: '$step' isn't here yet; it arrives in a later stage (see docs/BUILDING.md)." >&2
	exit 2 ;;
-h|--help|help)
	usage ;;
"")
	usage
	echo >&2
	echo "build.sh: for now only 'fetch' works: ./build.sh fetch" >&2
	exit 2 ;;
*)
	echo "build.sh: unknown step '$step'" >&2
	usage
	exit 2 ;;
esac
