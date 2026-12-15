#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# configure.sh <target>: run CMake for a target into OBJROOT (out/obj/<target>),
# using targets/<target>/cmake.options and target.env. Called by
# utils/build-script.
#
# Runs CMake only when it's needed: the first time, or when cmake.options or
# target.env changed since the last configure. CMake keeps settings in its
# cache, so an option deleted from cmake.options keeps its old value in an
# existing build directory; for a clean configure, use a new one:
# OBJROOT=out/obj/<new name> utils/build-script.
#
# A target whose target.env names a RUNTIME_PRESET builds against
# webkit-runtime: scripts/fetch-runtime.sh fetches the sysroot and runtime
# and writes the toolchain file CMake gets here.

set -eu

die() { echo "configure: $*" >&2; exit 1; }
say() { echo "configure: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
target=${1:?usage: configure.sh <target>}
tdir=$root/targets/$target
[ -f "$tdir/cmake.options" ] || die "no targets/$target/cmake.options"
[ -f "$tdir/target.env" ] || die "no targets/$target/target.env"

src=${WEBKIT_SRC:-${SRCROOT:-$root/src}/WebKit}
build=${BUILD_DIR:-${OBJROOT:-$root/out/obj/$target}}
[ -d "$src/Source" ] || die "no WebKit checkout at $src (run utils/build-script --fetch-only)"

# shellcheck disable=SC1090
. "$tdir/target.env"
for t in cmake ninja "$CC" "$CXX" pkg-config perl python3 ruby gperf unifdef; do
	command -v "$t" >/dev/null 2>&1 || die "needs $t (see targets/$target/deps.list)"
done

tc=
if [ -n "${RUNTIME_PRESET:-}" ]; then
	tc=$("$root/scripts/fetch-runtime.sh" "$target")
	# shellcheck disable=SC1091
	. "$tc/env"
fi

# What this configure is made from; unchanged means nothing to do.
stamp=$(cat "$tdir/cmake.options" "$tdir/target.env" ${tc:+"$tc/toolchain.cmake"} | cksum)
if [ -f "$build/build.ninja" ] && [ "$(cat "$build/.configure-stamp" 2>/dev/null)" = "$stamp" ]; then
	say "$build is configured and up to date"
	exit 0
fi

# The options, one argument per line, spaces kept.
set --
while IFS= read -r line || [ -n "$line" ]; do
	case $line in ''|'#'*) continue ;; esac
	set -- "$@" "$line"
done <"$tdir/cmake.options"
[ -z "$tc" ] || set -- "-DCMAKE_TOOLCHAIN_FILE=$tc/toolchain.cmake" "$@"

export LANG=C.UTF-8 LC_ALL=C.UTF-8
mkdir -p "$build"
say "cmake for $target ($# options) into $build"
CC=$CC CXX=$CXX cmake -S "$src" -B "$build" -G Ninja "$@"
printf '%s\n' "$stamp" >"$build/.configure-stamp"
