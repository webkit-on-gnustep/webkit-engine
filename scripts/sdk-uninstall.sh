#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# sdk-uninstall.sh <libraries> [destdir]: what `gmake uninstall` does. Remove
# exactly the files listed in <libraries>/wpe-webkit-2.0/webkit-engine.receipt
# (written by gmake install), then the folders that became empty. Nothing
# that isn't in the receipt is touched.

set -eu

say() { echo "webkit-engine: $*"; }

libs=${1:?} destdir=${2:-}
destdir=${destdir%/}
receipt=$libs/wpe-webkit-2.0/webkit-engine.receipt
if [ ! -f "$receipt" ]; then
	say "no engine installed in $libs (no receipt); nothing to remove"
	exit 0
fi

listed=$(mktemp "${TMPDIR:-/tmp}/webkit-engine-receipt.XXXXXX")
cp "$receipt" "$listed"
n=0
while IFS= read -r f; do
	[ -n "$f" ] || continue
	case $f in /*) ;; *) continue ;; esac
	if [ -e "$destdir$f" ] || [ -L "$destdir$f" ]; then
		rm -f "$destdir$f"
		n=$((n + 1))
	fi
done <"$listed"

# The engine's own folders (wpe-webkit-*, wpe-platform-*), deepest first, if
# they're empty now. The domain's own folders are never removed.
sed 's#/[^/]*$##' "$listed" |
	awk '{ n = split($0, p, "/"); d = ""; for (i = 2; i <= n; i++) { d = d "/" p[i]; print d } }' |
	grep -E '/wpe-(webkit|platform)-[^/]*(/|$)' | sort -u | awk '{ print length($0) "\t" $0 }' | sort -rn | cut -f2- |
while IFS= read -r d; do
	rmdir "$destdir$d" 2>/dev/null || true
done
rm -f "$listed"
say "removed $n files"
