#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# archive.sh <preset>: install the built engine into DSTROOT and pack it as a
# portable engine SDK. Called by utils/build-script --archive. See docs/SDK.md.
#
# 1. cmake --install --strip with DESTDIR=DSTROOT. The configure prefix is a
#    placeholder (/__webkit_engine__), so only the folders below it are kept:
#    Libraries/ and Headers/, named after the GNUstep folders gmake install
#    puts them in. Nothing in the archive names an install location.
# 2. Documentation/: BUILD-INFO, REQUIREMENTS (what gmake checks), RUNTIME-
#    DEPENDS (the Devuan packages behind them), NOTICE.md, LICENSES/.
# 3. MANIFEST (every file), then <name>.tar.zst in ARCHIVES with its .sha256.
#
# Environment (utils/build-script sets them): BUILD_DIR (OBJROOT), DSTROOT,
# ARCHIVES, WEBKIT_SRC. Each run stages into a new DSTROOT/<date-time>/;
# nothing is deleted.

set -eu

die() { echo "archive: $*" >&2; exit 1; }
say() { echo "archive: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: archive.sh <preset>}
tdir=$root/targets/$preset
[ -f "$tdir/target.env" ] || die "no targets/$preset"
src=${WEBKIT_SRC:-$root/src/WebKit}
build=${BUILD_DIR:-$root/out/obj/$preset}
dstbase=${DSTROOT:-$root/out/dst/$preset}
archives=${ARCHIVES:-$root/out/archives}
placeholder=/__webkit_engine__
[ -f "$build/build.ninja" ] || die "$build isn't built (run utils/build-script --preset $preset)"

for t in cmake ninja readelf ldconfig dpkg tar zstd sha256sum; do
	command -v "$t" >/dev/null 2>&1 || [ -x "/sbin/$t" ] || die "needs $t"
done
ldconfig=$(command -v ldconfig || echo /sbin/ldconfig)

# shellcheck disable=SC1090
. "$tdir/target.env"
# shellcheck disable=SC1091
. "$root/sources.lock"
export LANG=C.UTF-8 LC_ALL=C.UTF-8

# Bring the build up to date first. A finished build takes seconds here
# (WebKit always has a few steps ninja re-runs, so "ninja -n" never comes
# back empty); an unfinished one is finished, or stops the archive if it fails.
say "checking the build is up to date"
ninja -C "$build" >"$build/.archive-ninja.log" 2>&1 ||
	die "the build doesn't finish (see $build/.archive-ninja.log)"

run=$dstbase/$(date -u +%Y%m%d-%H%M%S)
[ -e "$run" ] && die "$run already exists"
mkdir -p "$run" "$archives"
work=$run/.work
mkdir -p "$work"

# 1. Install.
say "installing into $run"
DESTDIR=$run cmake --install "$build" --strip >"$work/install.log" ||
	die "cmake --install failed (see $work/install.log)"
tree=$run$placeholder
[ -d "$tree/Libraries" ] || die "nothing was installed under $placeholder/Libraries"
odd=$(cd "$tree" && ls -A | grep -v -x -e Libraries -e Headers -e Tools || true)
[ -z "$odd" ] || die "installed outside Libraries/ and Headers/: $odd"
if [ -d "$tree/Tools" ]; then
	[ -z "$(ls -A "$tree/Tools")" ] || die "programs were installed in Tools/; the archive has no place for them"
fi

pc=$(find "$tree/Libraries/pkgconfig" -name 'wpe-webkit-*.pc' | head -1)
[ -n "$pc" ] || die "no wpe-webkit .pc file was installed"
wpe_version=$(sed -n 's/^Version: *//p' "$pc")
short=$(printf '%s' "$WEBKIT_COMMIT" | cut -c1-10)
name=webkit-engine-$wpe_version-$short-$preset
sdk=$run/$name
# The placeholder's folder becomes the archive's top folder.
mv "$tree" "$sdk"
[ -d "$sdk/Tools" ] && rmdir "$sdk/Tools"
docs=$sdk/Documentation
mkdir -p "$docs/LICENSES"

# The ELF files, one per line.
elfs=$work/elf.list
find "$sdk" -type f | sort | while IFS= read -r f; do
	if readelf -h "$f" >/dev/null 2>&1; then printf '%s\n' "$f"; fi
done >"$elfs"
[ -s "$elfs" ] || die "no libraries or programs were installed"

# 2a. What the engine needs from the system: the libraries it links to that it
# doesn't carry, the packages they come from, and the newest glibc symbol
# version any of its files uses.
needed=$work/needed.list
while IFS= read -r f; do
	readelf -dW "$f" | sed -n 's/.*(NEEDED).*\[\(.*\)\]$/\1/p'
done <"$elfs" | sort -u >"$needed"
own=$work/own.list
find "$sdk" \( -type f -o -type l \) -name '*.so*' -exec basename {} \; | sort -u >"$own"
external=$(comm -23 "$needed" "$own")

libc_min=$(while IFS= read -r f; do readelf -VW "$f"; done <"$elfs" |
	grep -o 'GLIBC_[0-9][0-9.]*' | sed 's/^GLIBC_//' | sort -t. -k1,1n -k2,2n -k3,3n -u | tail -1)
[ -n "$libc_min" ] || die "found no glibc symbol versions in the engine"

owner() {	# owner <path>: the package that installed it, or nothing
	for p in "$1" "/usr$1" "$(readlink -f "$1")"; do
		pkg=$(dpkg -S "$p" 2>/dev/null | grep -v '^diversion' | head -1 | cut -d: -f1) || true
		[ -n "$pkg" ] && { printf '%s\n' "$pkg"; return; }
	done
}
pairs=$work/linked.pairs
: >"$pairs"
for so in $external; do
	path=$("$ldconfig" -p | awk -v s="$so" '$1 == s { print $NF; exit }')
	[ -n "$path" ] || die "$so: needed, but no installed library provides it"
	pkg=$(owner "$path")
	[ -n "$pkg" ] || die "$so: $path doesn't belong to any package"
	printf '%s %s\n' "$pkg" "$so" >>"$pairs"
done
loaded=
[ -f "$tdir/runtime.list" ] &&
	loaded=$(sed 's/#.*//' "$tdir/runtime.list" | awk 'NF { print $1 }' | tr '\n' ' ' | sed 's/ $//')

{
	echo "# Packages the engine needs on $preset, for the message gmake prints"
	echo "# when something is missing. Install them with:"
	echo "#   apt-get install --no-install-recommends \$(sed 's/#.*//' RUNTIME-DEPENDS)"
	echo "#"
	echo "# Linked: they provide the libraries the engine links to directly."
	sort "$pairs" | awk '
		$1 != p { if (p != "") printf "%-32s # %s\n", p, s; p = $1; s = $2; next }
		{ s = s " " $2 }
		END { if (p != "") printf "%-32s # %s\n", p, s }'
	if [ -n "$loaded" ]; then
		echo
		echo "# Loaded at run time (targets/$preset/runtime.list)."
		printf '%s\n' $loaded
	fi
} >"$docs/RUNTIME-DEPENDS"

q() { printf "%s='%s'\n" "$1" "$(printf '%s' "$2" | sed "s/'/'\\\\''/g")"; }
{
	echo "# What a system needs to run this engine (shell syntax). gmake reads it"
	echo "# before staging the engine and stops, naming what's missing, if the"
	echo "# system doesn't meet it."
	q PLATFORM "$preset"
	q LIBC glibc
	q LIBC_MIN "$libc_min"
	q SONAMES "$(printf '%s\n' $external | tr '\n' ' ' | sed 's/ $//')"
	q PACKAGES "$(cut -d' ' -f1 "$pairs" | sort -u | tr '\n' ' ' | sed 's/ $//')"
	q LOADED_PACKAGES "$loaded"
} >"$docs/REQUIREMENTS"

# 2b. License texts: every line of LICENSES/sources.list whose component the
# build uses. "Uses" means a build edge in build.ninja names a file under it.
used=$work/components.list
grep '^build ' "$build/build.ninja" |
	grep -o 'Source/ThirdParty/[A-Za-z0-9_.+-]*\(/Source/third_party/[A-Za-z0-9_.+-]*\)\{0,1\}' |
	sort -u >"$used"
listed=$work/listed.list
sed 's/#.*//' "$root/LICENSES/sources.list" | awk 'NF == 3 { print $1 }' | sort -u >"$listed"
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
engine_commit=$(git -C "$root" rev-parse HEAD 2>/dev/null || echo unknown)
if [ -n "$(git -C "$root" status --porcelain 2>/dev/null)" ]; then
	engine_commit="$engine_commit (with local changes)"
fi
{
	echo "# What this webkit-engine SDK was built from (shell syntax)."
	q NAME "$name"
	q PLATFORM "$preset"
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
	q CONFIGURE_PREFIX "$placeholder"
	q STRIPPED yes
	q BUILT "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} >"$docs/BUILD-INFO"

# 3. MANIFEST, then pack.
(cd "$sdk" && find . \( -type f -o -type l \) ! -name MANIFEST | sed 's#^\./##' | sort) >"$sdk/MANIFEST"

tarball=$archives/$name.tar.zst
[ -e "$tarball" ] && die "$tarball already exists"
say "packing $tarball"
set -- --owner=0 --group=0 --numeric-owner --sort=name
tar --version 2>/dev/null | grep -q 'GNU tar' || set --
tar -C "$run" "$@" -cf - "$name" | zstd -q -T0 -12 -o "$tarball"
(cd "$archives" && sha256sum "$name.tar.zst" >"$name.tar.zst.sha256")
for f in BUILD-INFO REQUIREMENTS RUNTIME-DEPENDS; do
	cp "$docs/$f" "$archives/$name.$f"
done
# The newest archive for this preset, for gmake and CI.
ln -sfn "$name.tar.zst" "$archives/webkit-engine-$preset-latest.tar.zst"

say "done: $tarball ($(du -h "$tarball" | cut -f1), $(du -sh "$sdk" | cut -f1) unpacked)"
say "$(wc -l <"$elfs" | tr -d ' ') ELF files; glibc $libc_min or newer; $(printf '%s\n' $external | grep -c .) system libraries; $(ls "$docs/LICENSES" | wc -l | tr -d ' ') license texts"
