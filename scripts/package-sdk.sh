#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# package-sdk.sh <target>: package the built engine as the engine SDK.
# Called by ./build.sh sdk. See docs/SDK.md.
#
# 1. Installs out/build/<target> into a staging root (cmake --install, with
#    DESTDIR, stripped): System/Library/Libraries, Headers, Application Support.
# 2. Adds System/Library/Documentation/webkit-engine: BUILD-INFO (what it was
#    built from), RUNTIME-DEPENDS (the packages it needs), NOTICE.md and the
#    license texts named in LICENSES/sources.list.
# 3. Packs System/ into webkit-engine-sdk-<target>.tar.zst, unpacked with
#    tar -C / (or anywhere, for a look).
#
# Every run writes a new directory, out/sdk/<target>/<date-time>/, and points
# out/sdk/<target>/latest at it; nothing is deleted. Old runs can be removed
# by hand. SDK_DIR=/path writes there instead (it must not exist yet).

set -eu

die() { echo "sdk: $*" >&2; exit 1; }
say() { echo "sdk: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
target=${1:?usage: package-sdk.sh <target>}
tdir=$root/targets/$target
[ -f "$tdir/target.env" ] || die "no targets/$target"
src=${WEBKIT_SRC:-$root/src/WebKit}
build=${BUILD_DIR:-$root/out/build/$target}
[ -f "$build/build.ninja" ] || die "$build isn't built (run ./build.sh build)"

for t in cmake ninja readelf ldconfig dpkg-query dpkg tar zstd sha256sum; do
	command -v "$t" >/dev/null 2>&1 || [ -x "/sbin/$t" ] || die "needs $t"
done
ldconfig=$(command -v ldconfig || echo /sbin/ldconfig)

# Bring the build up to date first. A finished build takes seconds here
# (WebKit always has a few steps ninja re-runs, so "ninja -n" never comes
# back empty); an unfinished one is finished, or stops packaging if it fails.
say "checking the build is up to date"
ninja -C "$build" >"$build/.sdk-ninja.log" 2>&1 ||
	die "the build doesn't finish (see $build/.sdk-ninja.log, or run ./build.sh build)"

# shellcheck disable=SC1090
. "$tdir/target.env"
# shellcheck disable=SC1091
. "$root/sources.lock"

name=webkit-engine-sdk-$target
if [ -n "${SDK_DIR:-}" ]; then
	out=$SDK_DIR
else
	out=$root/out/sdk/$target/$(date -u +%Y%m%d-%H%M%S)
fi
[ -e "$out" ] && die "$out already exists"
stage=$out/root
docs=$stage/System/Library/Documentation/webkit-engine
mkdir -p "$stage"

export LANG=C.UTF-8 LC_ALL=C.UTF-8

# 1. Install.
say "installing $build into $stage"
DESTDIR=$stage cmake --install "$build" --strip >"$out/install.log" ||
	die "cmake --install failed (see $out/install.log)"
[ -d "$stage/System" ] || die "nothing was installed under /System"
mkdir -p "$docs/LICENSES"

# The ELF files in the stage, one per line.
elfs=$out/elf.list
find "$stage" -type f | sort | while IFS= read -r f; do
	readelf -h "$f" >/dev/null 2>&1 && printf '%s\n' "$f"
done >"$elfs"
[ -s "$elfs" ] || die "no libraries or programs were installed"

# 2a. RUNTIME-DEPENDS: the packages that provide the libraries the SDK links
# to directly, plus targets/<target>/runtime.list.
needed=$out/needed.list
while IFS= read -r f; do
	readelf -dW "$f" | sed -n 's/.*(NEEDED).*\[\(.*\)\]$/\1/p'
done <"$elfs" | sort -u >"$needed"

# Sonames the SDK provides itself.
own=$out/own.list
find "$stage" \( -type f -o -type l \) -name '*.so*' -exec basename {} \; | sort -u >"$own"

owner() {	# owner <path>: the package that installed it, or nothing
	for p in "$1" "/usr$1" "$(readlink -f "$1")"; do
		pkg=$(dpkg -S "$p" 2>/dev/null | grep -v '^diversion' | head -1 | cut -d: -f1) || true
		[ -n "$pkg" ] && { printf '%s\n' "$pkg"; return; }
	done
}

pairs=$out/linked.pairs
: >"$pairs"
for so in $(comm -23 "$needed" "$own"); do
	path=$("$ldconfig" -p | awk -v s="$so" '$1 == s { print $NF; exit }')
	[ -n "$path" ] || die "$so: needed, but no installed library provides it"
	pkg=$(owner "$path")
	[ -n "$pkg" ] || die "$so: $path doesn't belong to any package"
	printf '%s %s\n' "$pkg" "$so" >>"$pairs"
done

{
	echo "# Packages the webkit-engine SDK for $target needs at run time."
	echo "# Made by scripts/package-sdk.sh. Install them with:"
	echo "#   apt-get install --no-install-recommends \$(sed 's/#.*//' RUNTIME-DEPENDS)"
	echo "#"
	echo "# Linked: they provide the libraries the SDK links to directly."
	sort "$pairs" | awk '
		$1 != p { if (p != "") printf "%-32s # %s\n", p, s; p = $1; s = $2; next }
		{ s = s " " $2 }
		END { if (p != "") printf "%-32s # %s\n", p, s }'
	if [ -f "$tdir/runtime.list" ]; then
		echo
		echo "# Loaded at run time (targets/$target/runtime.list)."
		grep -v '^[[:space:]]*#' "$tdir/runtime.list" | grep -v '^[[:space:]]*$'
	fi
} >"$docs/RUNTIME-DEPENDS"

# 2b. License texts: every line of LICENSES/sources.list whose component the
# build uses. "Uses" means a build edge in build.ninja names a file under it.
used=$out/components.list
grep '^build ' "$build/build.ninja" |
	grep -o 'Source/ThirdParty/[A-Za-z0-9_.+-]*\(/Source/third_party/[A-Za-z0-9_.+-]*\)\{0,1\}' |
	sort -u >"$used"

listed=$out/listed.list
sed 's/#.*//' "$root/LICENSES/sources.list" | awk 'NF == 3 { print $1 }' | sort -u >"$listed"

# libwebrtc's own directory counts as covered by its "Source/ThirdParty/libwebrtc" lines.
missing=$(sed 's#^\(Source/ThirdParty/libwebrtc\)/Source$#\1#' "$used" | sort -u | comm -23 - "$listed")
[ -z "$missing" ] || die "the build uses bundled code with no line in LICENSES/sources.list: $missing"

sed 's/#.*//' "$root/LICENSES/sources.list" | while read -r comp file lname; do
	[ -n "$comp" ] || continue
	if [ "$comp" != - ] && ! grep -qx "$comp" "$used"; then
		continue
	fi
	[ -f "$src/$file" ] || die "LICENSES/sources.list: no $file in the checkout"
	cp "$src/$file" "$docs/LICENSES/$lname"
done
cp "$root/NOTICE.md" "$docs/NOTICE.md"

# 2c. BUILD-INFO.
pc=$(find "$stage" -name 'wpe-webkit-*.pc' | head -1)
[ -n "$pc" ] || die "no wpe-webkit .pc file was installed"
wpe_version=$(sed -n 's/^Version: *//p' "$pc")
engine_commit=$(git -C "$root" rev-parse HEAD 2>/dev/null || echo unknown)
if [ -n "$(git -C "$root" status --porcelain 2>/dev/null)" ]; then
	engine_commit="$engine_commit (with local changes)"
fi
q() { printf "%s='%s'\n" "$1" "$(printf '%s' "$2" | sed "s/'/'\\\\''/g")"; }
{
	echo "# What this webkit-engine SDK was built from (shell syntax)."
	q TARGET "$target"
	q WPE_VERSION "$wpe_version"
	q WEBKIT_REPO "$WEBKIT_REPO"
	q WEBKIT_COMMIT "$WEBKIT_COMMIT"
	q WEBKIT_COMMIT_DATE "$WEBKIT_COMMIT_DATE"
	q ENGINE_REPO https://github.com/webkit-on-gnustep/webkit-engine
	q ENGINE_COMMIT "$engine_commit"
	q PATCHES "$(cd "$root/patches" && ls ./*.patch 2>/dev/null | sed 's#^\./##' | tr '\n' ' ' | sed 's/ $//')"
	q IMAGE "${IMAGE:-}"
	q COMPILER "$("$CXX" --version | head -1)"
	q CMAKE_OPTIONS_CKSUM "$(cksum <"$tdir/cmake.options" | cut -d' ' -f1)"
	q STRIPPED yes
	q BUILT "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} >"$docs/BUILD-INFO"

# 3. Pack.
tarball=$out/$name.tar.zst
say "packing $tarball"
set -- --owner=0 --group=0 --numeric-owner --sort=name
tar --version 2>/dev/null | grep -q 'GNU tar' || set --
tar -C "$stage" "$@" -cf - System | zstd -q -T0 -12 -o "$tarball"

# Copies next to the tarball, named for the release page.
cp "$docs/BUILD-INFO" "$out/$name.BUILD-INFO"
cp "$docs/RUNTIME-DEPENDS" "$out/$name.RUNTIME-DEPENDS"
(cd "$out" && sha256sum "$name.tar.zst" >"$name.tar.zst.sha256")

[ -n "${SDK_DIR:-}" ] || ln -sfn "$(basename "$out")" "$root/out/sdk/$target/latest"

say "done: $tarball ($(du -h "$tarball" | cut -f1), $(du -sh "$stage/System" | cut -f1) unpacked)"
say "$(wc -l <"$elfs" | tr -d ' ') ELF files; $(grep -c '^[a-z0-9]' "$docs/RUNTIME-DEPENDS") runtime packages; $(ls "$docs/LICENSES" | wc -l | tr -d ' ') license texts"
