#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# mkrootfs.sh: make a bare Devuan root filesystem as a tarball (layer 1 of the
# build image). Everything inside the tarball comes from Devuan, checked
# against Devuan's keyring; the machine running this only hosts the tools.
#
# Usage: mkrootfs.sh <image.env> <output-directory>
# Needs root (debootstrap), plus curl or wget, tar, and dpkg-deb or ar.
# Prints the path of the tarball it wrote as its last line.
#
# It never deletes anything: each run works in a new directory under the
# output directory (rootfs-work.<time>.<pid>). Remove old ones yourself.

set -eu

die() { echo "mkrootfs: $*" >&2; exit 1; }
say() { echo "mkrootfs: $*" >&2; }

[ $# -eq 2 ] || die "usage: mkrootfs.sh <image.env> <output-directory>"
env_file=$1
out=$2
[ -f "$env_file" ] || die "no such file: $env_file"
# shellcheck disable=SC1090
. "$env_file"
[ "$(id -u)" = 0 ] || die "needs root: debootstrap creates device nodes and runs chroot"

fetch() { # fetch <url> <file>
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL -o "$2" "$1"
	elif command -v wget >/dev/null 2>&1; then
		wget -q -O "$2" "$1"
	else
		die "needs curl or wget"
	fi
}

sha256() { # sha256 <file>: prints the hex digest
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | cut -d' ' -f1
	else
		shasum -a 256 "$1" | cut -d' ' -f1
	fi
}

extract_deb() { # extract_deb <file.deb> <directory>
	mkdir -p "$2"
	if command -v dpkg-deb >/dev/null 2>&1; then
		dpkg-deb -x "$1" "$2"
	else
		(cd "$2" && ar x "$1" && tar -xf data.tar.*)
	fi
}

get_deb() { # get_deb <pool path> <sha256> <name>: fetch, check, extract; prints the directory
	file=$work/$3.deb
	say "fetching $MIRROR/$1"
	fetch "$MIRROR/$1" "$file"
	got=$(sha256 "$file")
	[ "$got" = "$2" ] || die "$3: SHA-256 is $got, expected $2 (image.env)"
	extract_deb "$file" "$work/$3"
	echo "$work/$3"
}

mkdir -p "$out"
out=$(cd "$out" && pwd)
stamp=$(date -u +%Y%m%d%H%M%S)
work=$out/rootfs-work.$stamp.$$
mkdir "$work"

# Devuan's keyring, and a check that it holds excalibur's signing key.
keyring_dir=$(get_deb "$KEYRING_DEB" "$KEYRING_SHA256" keyring)
keyring=$keyring_dir/usr/share/keyrings/devuan-archive-keyring.pgp
[ -f "$keyring" ] || die "devuan-archive-keyring.pgp missing from the keyring package"
if command -v gpg >/dev/null 2>&1; then
	if gpg --show-keys --with-colons "$keyring" 2>/dev/null | grep -q "^fpr:*$KEYRING_FPR:"; then
		say "keyring holds excalibur's signing key $KEYRING_FPR"
	else
		die "keyring does not hold $KEYRING_FPR (see image.env)"
	fi
else
	say "gpg not found: relying on the keyring package's SHA-256 only"
fi

# Devuan's debootstrap, run from where it was unpacked.
debootstrap_dir=$(get_deb "$DEBOOTSTRAP_DEB" "$DEBOOTSTRAP_SHA256" debootstrap)

rootfs=$work/rootfs
say "debootstrap $SUITE ($ARCH) from $MIRROR"
DEBOOTSTRAP_DIR=$debootstrap_dir/usr/share/debootstrap \
	"$debootstrap_dir/usr/sbin/debootstrap" \
	--variant=minbase --arch="$ARCH" --keyring="$keyring" \
	--include=devuan-keyring \
	"$SUITE" "$rootfs" "$MIRROR" >&2

# Record what layer 1 contains, then drop downloaded .debs.
mkdir -p "$rootfs/etc/webkit-on-gnustep"
chroot "$rootfs" dpkg-query -W -f '${Package} ${Version}\n' >"$rootfs/etc/webkit-on-gnustep/packages-base.txt"
chroot "$rootfs" apt-get clean

tarball=$out/devuan-$SUITE-$ARCH-rootfs.$stamp.tar
tar -C "$rootfs" --numeric-owner -cf "$tarball" .
say "wrote $tarball"
echo "$tarball"
