#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# configure.sh <target>: run CMake for a target into out/build/<target>,
# using targets/<target>/cmake.options and target.env. Called by
# ./build.sh build.
#
# Runs CMake only when it's needed: the first time, or when cmake.options or
# target.env changed since the last configure. CMake keeps settings in its
# cache, so an option deleted from cmake.options keeps its old value in an
# existing build directory; for a clean configure, use a new one:
# BUILD_DIR=out/build/<new name> ./build.sh build.

set -eu

die() { echo "configure: $*" >&2; exit 1; }
say() { echo "configure: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
target=${1:?usage: configure.sh <target>}
tdir=$root/targets/$target
[ -f "$tdir/cmake.options" ] || die "no targets/$target/cmake.options"
[ -f "$tdir/target.env" ] || die "no targets/$target/target.env"

src=${WEBKIT_SRC:-$root/src/WebKit}
build=${BUILD_DIR:-$root/out/build/$target}
[ -d "$src/Source" ] || die "no WebKit checkout at $src (run ./build.sh fetch)"

# shellcheck disable=SC1090
. "$tdir/target.env"
for t in cmake ninja "$CC" "$CXX" pkg-config perl python3 ruby gperf unifdef; do
	command -v "$t" >/dev/null 2>&1 || die "needs $t (see targets/$target/deps.list)"
done

# What this configure is made from; unchanged means nothing to do.
stamp=$(cat "$tdir/cmake.options" "$tdir/target.env" | cksum)
if [ -f "$build/build.ninja" ] && [ "$(cat "$build/.configure-stamp" 2>/dev/null)" = "$stamp" ]; then
	say "out/build/$target is configured and up to date"
	exit 0
fi

# The options, one argument per line, spaces kept.
set --
while IFS= read -r line || [ -n "$line" ]; do
	case $line in ''|'#'*) continue ;; esac
	set -- "$@" "$line"
done <"$tdir/cmake.options"

export LANG=C.UTF-8 LC_ALL=C.UTF-8
mkdir -p "$build"
say "cmake for $target ($# options) into $build"
CC=$CC CXX=$CXX cmake -S "$src" -B "$build" -G Ninja "$@"
printf '%s\n' "$stamp" >"$build/.configure-stamp"
