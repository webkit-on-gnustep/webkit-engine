#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# sdk-stage.sh: what `gmake` does. Check this system, find the engine SDK for
# it, verify it and stage it in STAGE (obj/webkit-engine), ready for
# `gmake install`. Builds nothing and installs no packages.
#
#   1. Check the C library: glibc's version on Linux (musl isn't supported),
#      the FreeBSD userland's version on FreeBSD and NextBSD.
#   2. Find the SDK: SDK=, else the newest local utils/build-script --archive
#      result, else what's already staged, else download ENGINE_RELEASE's SDK
#      for this platform (unless NO_DOWNLOAD=yes).
#   3. Verify it: its .sha256 when there is one, that it's for this platform,
#      and its REQUIREMENTS: the minimum C library and the system libraries.
#   4. Stage it: unpack into STAGE/sdk/ and record it in STAGE/STAGED.
#
# Environment (from the GNUmakefile): STAGE, SDK, NO_DOWNLOAD,
# ENGINE_RELEASE. WEBKIT_ENGINE_PLATFORM overrides the platform detection
# (for testing).

set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
stage=${STAGE:?}
release=${ENGINE_RELEASE:-continuous}
repo_url=https://github.com/webkit-on-gnustep/webkit-engine

say() { echo "webkit-engine: $*"; }
die() { echo "webkit-engine: $*" >&2; exit 1; }

# The SDK platforms that exist, as "name: who it's for".
supported() {
	cat <<'EOF'
  linux-amd64: Linux with glibc 2.31 or newer, amd64
  linux-arm64: Linux with glibc 2.31 or newer, arm64
  freebsd15-amd64: FreeBSD 15.1 or newer 15.x, or NextBSD 27, amd64
  freebsd15-arm64: FreeBSD 15.1 or newer 15.x, or NextBSD 27, arm64
EOF
}

unsupported() {
	{
		echo "webkit-engine: $1 is not supported."
		echo "  Supported:"
		supported
		echo "  To use your own build:  utils/build-script --archive, then gmake"
		echo "  Or pass one:            gmake SDK=/path/to/webkit-engine-<...>.tar.zst"
	} >&2
	exit 1
}

# 1. This system.
arch=$(uname -m)
case $arch in x86_64|amd64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; esac
os=$(uname -s)
libc= libc_version= describe=
case $os in
Linux)
	if v=$(getconf GNU_LIBC_VERSION 2>/dev/null); then
		libc=glibc libc_version=${v#glibc }
	else
		libc=other
	fi
	id= version_id= pretty=
	if [ -r /etc/os-release ]; then
		# shellcheck disable=SC1091
		id=$(. /etc/os-release && printf '%s' "${ID:-}")
		version_id=$(. /etc/os-release && printf '%s' "${VERSION_ID:-}")
		pretty=$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-Linux}")
	fi
	describe="${pretty:-Linux} ($arch)"
	[ "$libc" = glibc ] || unsupported "$describe without glibc"
	# One portable SDK per architecture, for any glibc Linux; the SDK's
	# REQUIREMENTS say which glibc it needs (checked below).
	platform=
	case $arch in
	amd64|arm64) platform=linux-$arch ;;
	esac
	;;
FreeBSD|NextBSD)
	libc=freebsd
	if [ -x /usr/bin/sw_vers ] && v=$(/usr/bin/sw_vers -freebsdRelease 2>/dev/null) && [ -n "$v" ]; then
		:
	else
		v=$(freebsd-version -u 2>/dev/null || uname -r)
	fi
	libc_version=${v%%-*}
	describe="$os $(uname -r) ($arch)"
	# One SDK per FreeBSD major release and architecture; NextBSD reports
	# the FreeBSD release its userland follows. REQUIREMENTS say the
	# minor release it needs (checked below).
	platform=
	case ${libc_version%%.*}-$arch in
	15-amd64|15-arm64) platform=freebsd15-$arch ;;
	esac
	;;
*)
	unsupported "$os ($arch)"
	;;
esac
platform=${WEBKIT_ENGINE_PLATFORM:-$platform}

# Version compare: is $1 >= $2 (dotted numbers)?
version_ge() {
	[ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | head -1)" = "$2" ]
}

sha256_of() {
	if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
	else sha256 -q "$1"; fi
}

download() {	# download <url> <file>
	if command -v fetch >/dev/null 2>&1; then fetch -q -o "$2" "$1"
	elif command -v curl >/dev/null 2>&1; then curl -fsSL -o "$2" "$1"
	elif command -v wget >/dev/null 2>&1; then wget -q -O "$2" "$1"
	else die "can't download $1: no fetch, curl or wget"; fi
}

mkdir -p "$stage"

# 2. Find the SDK.
tarball=
if [ -n "${SDK:-}" ]; then
	[ -f "$SDK" ] || die "SDK=$SDK: no such file"
	tarball=$(cd "$(dirname "$SDK")" && pwd)/$(basename "$SDK")
elif [ -n "$platform" ] && [ -e "$root/out/archives/webkit-engine-$platform-latest.tar.zst" ]; then
	tarball=$(cd "$root/out/archives" && pwd -P)/$(readlink "$root/out/archives/webkit-engine-$platform-latest.tar.zst" || basename "webkit-engine-$platform-latest.tar.zst")
	say "using your build: $tarball"
elif [ -f "$stage/STAGED" ] && { [ -z "$platform" ] || [ "$(sed -n 's/^PLATFORM=//p' "$stage/STAGED")" = "$platform" ]; }; then
	say "already staged: $(sed -n 's/^SDK=//p' "$stage/STAGED")"
	exit 0
elif [ -z "$platform" ]; then
	unsupported "$describe"
else
	[ "${NO_DOWNLOAD:-}" = yes ] && die "no SDK for $platform here, and NO_DOWNLOAD=yes. Pass one with SDK=, or build one with utils/build-script --archive."
	mkdir -p "$stage/downloads"
	name=webkit-engine-$platform.tar.zst
	url=$repo_url/releases/download/$release/$name
	say "downloading $url"
	download "$url" "$stage/downloads/$name" || die "download failed: $url"
	download "$url.sha256" "$stage/downloads/$name.sha256" || die "download failed: $url.sha256"
	tarball=$stage/downloads/$name
fi

# 3. Verify it.
if [ -f "$tarball.sha256" ]; then
	want=$(cut -d' ' -f1 <"$tarball.sha256")
	[ "$(sha256_of "$tarball")" = "$want" ] || die "$(basename "$tarball") doesn't match its .sha256; download it again"
	say "checksum ok"
else
	say "no .sha256 next to $(basename "$tarball"); not checking its checksum"
fi

# 4. Stage it (unpacked first: its REQUIREMENTS are inside).
command -v zstd >/dev/null 2>&1 || die "needs zstd to unpack the SDK"
unpack=$stage/sdk
mkdir -p "$unpack"
top=$(zstd -dc <"$tarball" | tar -tf - | head -1 | cut -d/ -f1)
[ -n "$top" ] || die "$(basename "$tarball") is empty or not an SDK"
if [ ! -d "$unpack/$top" ]; then
	zstd -dc <"$tarball" | tar -C "$unpack" -xf -
fi
sdk=$unpack/$top
req=$sdk/Documentation/REQUIREMENTS
[ -f "$req" ] || die "$(basename "$tarball") has no Documentation/REQUIREMENTS"
r() { sed -n "s/^$1='\(.*\)'$/\1/p" "$req"; }

sdk_platform=$(r PLATFORM)
[ -n "$platform" ] || unsupported "$describe"
[ "$sdk_platform" = "$platform" ] ||
	die "$(basename "$tarball") is for $sdk_platform; this system needs $platform"

need_libc=$(r LIBC) need_version=$(r LIBC_MIN)
[ "$need_libc" = "$libc" ] || die "the SDK needs $need_libc; this system has $libc"
version_ge "$libc_version" "$need_version" ||
	die "the SDK needs $need_libc $need_version or newer; this system has $libc_version"
say "$libc $libc_version (needs $need_version or newer): ok"

# The system libraries it links to, by soname: in the dynamic linker's cache
# (Linux), or in the folders it searches (FreeBSD/NextBSD, which may have no
# hints file), or on LD_LIBRARY_PATH.
search_dirs=$(printf '%s\n' "${LD_LIBRARY_PATH:-}" | tr ':' '\n')
if [ "$os" = Linux ]; then
	have=$( (ldconfig -p 2>/dev/null || /sbin/ldconfig -p 2>/dev/null) | awk '{ print $1 }' | sort -u)
else
	have=$(ldconfig -r 2>/dev/null | sed -n 's#.*=> .*/\(lib[^/]*\)$#\1#p' | sort -u)
	search_dirs="$search_dirs
/lib
/usr/lib
/usr/lib/system
/System/Library/Libraries
/usr/X11/lib
/usr/local/lib
$(cat /etc/ld-elf.so.conf 2>/dev/null | sed 's/#.*//')"
fi
present() {	# present <soname>
	printf '%s\n' "$have" | grep -qx "$1" && return 0
	found=$(printf '%s\n' "$search_dirs" | while IFS= read -r d; do
		if [ -n "$d" ] && [ -e "$d/$1" ]; then echo y; break; fi
	done)
	[ -n "$found" ]
}
missing=
for so in $(r SONAMES); do
	present "$so" || missing="$missing $so"
done
if [ -n "$missing" ]; then
	{
		echo "webkit-engine: this system is missing libraries the engine needs:"
		for so in $missing; do echo "  $so"; done
		if [ -f "$sdk/Documentation/RUNTIME-DEPENDS" ] && command -v apt-get >/dev/null 2>&1; then
			pkgs=$(for so in $missing; do grep -E "#.* $so( |\$)" "$sdk/Documentation/RUNTIME-DEPENDS" | awk '{ print $1 }'; done | sort -u | tr '\n' ' ')
			echo "Install them with:"
			echo "  sudo apt-get install --no-install-recommends $pkgs"
		fi
	} >&2
	exit 1
fi
say "$(printf '%s\n' $(r SONAMES) | grep -c .) system libraries: ok"

# Packages loaded at run time (TLS, GStreamer plugins), where we can tell.
loaded=$(r LOADED_PACKAGES)
if [ -n "$loaded" ] && command -v dpkg-query >/dev/null 2>&1; then
	miss=
	for p in $loaded; do
		dpkg-query -W -f='${Status}\n' "$p" 2>/dev/null | grep -q 'install ok installed' || miss="$miss $p"
	done
	if [ -n "$miss" ]; then
		echo "webkit-engine: these packages the engine loads at run time are missing:$miss" >&2
		echo "Install them with:" >&2
		echo "  sudo apt-get install --no-install-recommends$miss" >&2
		exit 1
	fi
	say "run-time packages: ok"
fi

{
	echo "PLATFORM=$platform"
	echo "SDK=$sdk"
	echo "FROM=$tarball"
} >"$stage/STAGED"
say "staged $top in $sdk"
say "next: gmake install (into the ${GNUSTEP_INSTALLATION_DOMAIN:-LOCAL} domain)"
