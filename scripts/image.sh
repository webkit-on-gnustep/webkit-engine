#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# image.sh: build a target's build image (and optionally push it), the same way
# on your machine and in CI. See docs/IMAGES.md.
#
# Usage: scripts/image.sh <target> [--push] [--engine docker|podman]
#   <target>   a directory under targets/ that has image/image.env,
#              for example devuan6-amd64
#   --push     push both layers to GitHub Packages (log in first)
#   --engine   container tool to use (default: docker, else podman)
#
# Layer 1 is made by targets/<target>/image/mkrootfs.sh, which needs root; when
# this script isn't run as root it runs that one step with sudo.

set -eu

die() { echo "image: $*" >&2; exit 1; }
say() { echo "image: $*" >&2; }
usage() { sed -n '5,12s/^# \{0,1\}//p' "$0"; }

root=$(cd "$(dirname "$0")/.." && pwd)
target=
push=no
engine=

while [ $# -gt 0 ]; do
	case $1 in
	--push) push=yes ;;
	--engine) [ $# -ge 2 ] || die "--engine needs a value"; engine=$2; shift ;;
	-h|--help) usage; exit 0 ;;
	-*) die "unknown option: $1" ;;
	*) [ -z "$target" ] || die "only one target"; target=$1 ;;
	esac
	shift
done
[ -n "$target" ] || { usage; exit 2; }

dir=$root/targets/$target/image
[ -f "$dir/image.env" ] || die "targets/$target has no image (no image/image.env)"
# shellcheck disable=SC1091
. "$dir/image.env"

if [ -z "$engine" ]; then
	if command -v docker >/dev/null 2>&1; then engine=docker
	elif command -v podman >/dev/null 2>&1; then engine=podman
	else die "needs docker or podman"
	fi
fi

base_ref=$BASE_IMAGE:$BASE_TAG
build_ref=$BUILD_IMAGE:$BUILD_TAG
source_label=org.opencontainers.image.source=https://github.com/webkit-on-gnustep/webkit-engine
out=$root/out/images
mkdir -p "$out"

# Layer 1.
say "layer 1: $base_ref"
if [ "$(id -u)" = 0 ]; then
	tarball=$(sh "$dir/mkrootfs.sh" "$dir/image.env" "$out" | tail -n 1)
else
	say "running mkrootfs.sh with sudo (debootstrap needs root)"
	tarball=$(sudo sh "$dir/mkrootfs.sh" "$dir/image.env" "$out" | tail -n 1)
fi
[ -f "$tarball" ] || die "mkrootfs.sh did not produce a tarball"
"$engine" import \
	--change 'CMD ["/bin/bash"]' \
	--change "LABEL $source_label" \
	"$tarball" "$base_ref" >/dev/null

# Layer 2.
say "layer 2: $build_ref"
"$engine" build \
	--build-arg BASE="$base_ref" \
	--label "$source_label" \
	-f "$dir/Containerfile" \
	-t "$build_ref" \
	"$root/targets/$target"

# What's inside.
os=$("$engine" run --rm "$build_ref" sh -c '. /etc/os-release && echo "$PRETTY_NAME"')
count=$("$engine" run --rm "$build_ref" sh -c 'wc -l </etc/webkit-on-gnustep/packages-build.txt')
say "$build_ref: $os, $count packages"

if [ "$push" = yes ]; then
	"$engine" push "$base_ref"
	"$engine" push "$build_ref"
fi

digest() { "$engine" image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$1" | head -n 1; }
base_digest=$(digest "$base_ref")
build_digest=$(digest "$build_ref")

summary() {
	echo "### Build image: $target"
	echo
	echo "- System: $os"
	echo "- Packages: $count"
	if [ "$push" = yes ]; then
		echo "- Layer 1: \`${base_digest:-$base_ref}\`"
		echo "- Layer 2: \`${build_digest:-$build_ref}\`"
	else
		echo "- Not pushed (no --push)"
	fi
	echo
	echo "<details><summary>Packages in layer 2</summary>"
	echo
	echo '```'
	"$engine" run --rm "$build_ref" cat /etc/webkit-on-gnustep/packages-build.txt
	echo '```'
	echo "</details>"
}
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
	summary >>"$GITHUB_STEP_SUMMARY"
fi
say "done: $build_ref${build_digest:+ ($build_digest)}"
