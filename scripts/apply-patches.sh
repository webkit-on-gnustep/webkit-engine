#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# apply-patches.sh: apply patches/*.patch, in name order, to the
# WebKit checkout (src/WebKit, or $WEBKIT_SRC). Called by utils/build-script.
#
# Safe to run any number of times: a patch that's already applied is skipped.
# A patch that neither applies nor is already applied stops the build (the
# pin moved and the patch needs updating).
#
# When the pin moves, fetch-source.sh stashes the applied patches (git stash)
# before checking out the new commit, and the next build applies them again.

set -eu

die() { echo "patches: $*" >&2; exit 1; }
say() { echo "patches: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
src=${WEBKIT_SRC:-${SRCROOT:-$root/src}/WebKit}
[ -d "$src/Source" ] || die "no WebKit checkout at $src (run utils/build-script --fetch-only)"

list=$(ls "$root"/patches/*.patch 2>/dev/null | sort) || true
[ -n "$list" ] || { say "no patches"; exit 0; }

for p in $list; do
	name=$(basename "$p")
	if git -C "$src" apply --reverse --check "$p" 2>/dev/null; then
		say "already applied: $name"
	elif git -C "$src" apply --check "$p" 2>/dev/null; then
		git -C "$src" apply "$p"
		say "applied $name"
	else
		die "$name doesn't apply to $src; it needs updating for this WebKit commit"
	fi
done
