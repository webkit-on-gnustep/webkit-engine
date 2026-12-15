#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# publish-continuous.sh <dir>: CI on main only. Moves the "continuous" tag to
# this commit (making the release if there's none), replaces the files in
# <dir> on it (webkit-engine-<platform>.tar.zst, its .sha256, .BUILD-INFO,
# .REQUIREMENTS, .RUNTIME-DEPENDS), and rewrites the release notes from every
# platform's BUILD-INFO on the release, so each workflow publishing its own
# platforms leaves the others' notes alone.
#
# Needs: gh, GH_TOKEN, GH_REPO, GITHUB_SHA.

set -eu

dir=${1:?usage: publish-continuous.sh DIR}
tag=continuous
: "${GH_REPO:?}" "${GITHUB_SHA:?}"

if gh release view "$tag" >/dev/null 2>&1; then
	gh api -X PATCH "repos/$GH_REPO/git/refs/tags/$tag" -f sha="$GITHUB_SHA" -F force=true >/dev/null
else
	gh release create "$tag" --prerelease --target "$GITHUB_SHA" \
	    --title "Engine SDK (continuous)" --notes "Built from main."
fi
gh release upload "$tag" --clobber "$dir"/*

info=$(mktemp -d)
gh release download "$tag" --pattern '*.BUILD-INFO' --dir "$info" --clobber
{
	echo "The engine SDK, built from \`main\`. Each platform's files are replaced when main changes it."
	echo "Install one with the GNUmakefile (\`gmake && gmake install\`), which picks this system's platform; see docs/SDK.md."
	for f in "$info"/*.BUILD-INFO; do
		p=$(basename "$f" .BUILD-INFO)
		p=${p#webkit-engine-}
		echo
		echo "**$p**"
		echo
		echo '```'
		sed '/^#/d' "$f"
		echo '```'
	done
} >"$info/notes.md"
gh release edit "$tag" --notes-file "$info/notes.md"
echo "published: $(ls "$dir" | tr '\n' ' ')"
