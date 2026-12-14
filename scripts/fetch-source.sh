#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# fetch-source.sh: check out the pinned WebKit commit (sources.lock) into
# src/WebKit, shallow and sparse: one commit, no history, no tests.
# Called by utils/build-script. See docs/BUILDING.md.
#
# WEBKIT_SRC=/path/to/WebKit uses an existing checkout instead (for example a
# full clone you work on upstream patches in). It's used as it is; if it isn't
# at the pinned commit you get a warning, and nothing in it is changed.
#
# Running it again is cheap: if src/WebKit is already at the pin it does
# nothing; if the pin moved, it fetches just the new commit. It never deletes
# anything: local changes (such as applied patches) are stashed before the
# checkout moves.

set -eu

die() { echo "fetch: $*" >&2; exit 1; }
say() { echo "fetch: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck disable=SC1091
. "$root/sources.lock"
[ -n "${WEBKIT_REPO:-}" ] && [ -n "${WEBKIT_COMMIT:-}" ] || die "sources.lock needs WEBKIT_REPO and WEBKIT_COMMIT"
command -v git >/dev/null 2>&1 || die "needs git"

if [ -n "${WEBKIT_SRC:-}" ]; then
	[ -d "$WEBKIT_SRC/Source" ] || die "WEBKIT_SRC=$WEBKIT_SRC doesn't look like a WebKit checkout (no Source/)"
	head=$(git -C "$WEBKIT_SRC" rev-parse HEAD 2>/dev/null || echo unknown)
	if [ "$head" != "$WEBKIT_COMMIT" ]; then
		say "warning: $WEBKIT_SRC is at $head, the pin is $WEBKIT_COMMIT; using it as it is"
	fi
	say "using $WEBKIT_SRC"
	exit 0
fi

dest=${SRCROOT:-$root/src}/WebKit

if [ ! -d "$dest/.git" ]; then
	say "new checkout in src/WebKit"
	mkdir -p "$dest"
	git -C "$dest" init -q
	git -C "$dest" remote add origin "$WEBKIT_REPO"
	# A partial clone: file contents are downloaded only for what's checked out.
	git -C "$dest" config remote.origin.promisor true
	git -C "$dest" config remote.origin.partialclonefilter blob:none
	git -C "$dest" config core.sparseCheckout true
	git -C "$dest" config core.sparseCheckoutCone false
fi

# The patterns, every time, so changes to sparse-checkout.list take effect.
grep -v '^#' "$root/scripts/sparse-checkout.list" >"$dest/.git/info/sparse-checkout"

current=$(git -C "$dest" rev-parse -q --verify HEAD 2>/dev/null || true)
if [ "$current" = "$WEBKIT_COMMIT" ]; then
	git -C "$dest" checkout -q --detach "$WEBKIT_COMMIT"
	say "src/WebKit is already at $WEBKIT_COMMIT"
	exit 0
fi

start=$(date +%s)
say "fetching $WEBKIT_COMMIT from $WEBKIT_REPO"
git -C "$dest" fetch -q --depth 1 --filter=blob:none origin "$WEBKIT_COMMIT"
# Local changes (our patches, applied by utils/build-script, or your own edits)
# are kept in a stash, not thrown away; the build applies the patches again.
if [ -n "$current" ] && [ -n "$(git -C "$dest" status --porcelain --untracked-files=no)" ]; then
	git -C "$dest" stash push -q -m "webkit-engine: local changes at $current"
	say "local changes in src/WebKit kept in a stash (git -C src/WebKit stash list)"
fi
say "checking out (downloads the files in the sparse list)"
git -C "$dest" checkout -q --detach FETCH_HEAD

got=$(git -C "$dest" rev-parse HEAD)
[ "$got" = "$WEBKIT_COMMIT" ] || die "checked out $got, expected $WEBKIT_COMMIT"
end=$(date +%s)
size=$(du -sh "$dest" 2>/dev/null | cut -f1)
say "src/WebKit is at $WEBKIT_COMMIT ($size, $((end - start)) s)"
