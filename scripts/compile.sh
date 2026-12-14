#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# compile.sh <target> [minutes]: run ninja in OBJROOT (out/obj/<target>). Called by
# utils/build-script.
#
# With a time limit, ninja is stopped after that many minutes and the script
# exits 3. The build directory stays consistent, so running it again carries
# on where it stopped (CI uses this to stay inside a job's time limit, with
# ccache carrying the work to the next run).
#
# Exit: 0 built, 3 out of time, anything else failed.

set -eu

die() { echo "compile: $*" >&2; exit 1; }
say() { echo "compile: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
target=${1:?usage: compile.sh <target> [minutes]}
minutes=${2:-}
build=${BUILD_DIR:-${OBJROOT:-$root/out/obj/$target}}
[ -f "$build/build.ninja" ] || die "$build isn't configured"

export LANG=C.UTF-8 LC_ALL=C.UTF-8
start=$(date +%s)
rc=0
if [ -n "$minutes" ]; then
	say "ninja for at most $minutes minutes"
	timeout -s INT -k 120 "${minutes}m" ninja -C "$build" || rc=$?
else
	ninja -C "$build" || rc=$?
fi
took=$(( ($(date +%s) - start) / 60 ))

case $rc in
0)
	say "built in $took min"
	exit 0 ;;
124|130)
	left=$(ninja -C "$build" -n 2>/dev/null | grep -c '^\[' || true)
	say "time limit reached after $took min; $left steps left; run it again to carry on"
	exit 3 ;;
*)
	die "ninja failed ($rc) after $took min" ;;
esac
