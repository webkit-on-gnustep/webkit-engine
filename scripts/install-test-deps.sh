#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# install-test-deps.sh: on a plain Linux system (a CI container), install
# what scripts/test-relocation.sh needs to run a portable SDK: a C compiler,
# pkg-config, zstd and tar, and the libraries the SDK leaves to the OS
# (Mesa's EGL and GLES with its software driver, libepoxy, libdrm,
# Fontconfig, FreeType, xkbcommon and its headers, libpng, expat, zlib,
# ALSA), a font, and CA certificates. Picks the package manager from
# /etc/os-release. Nothing else: no GLib, libsoup or GStreamer, which the
# SDK carries itself.

set -eu

. /etc/os-release
family="$ID ${ID_LIKE:-}"
case $family in
*debian*|*ubuntu*)
	export DEBIAN_FRONTEND=noninteractive
	apt-get update -q
	# Names that changed with the 64-bit time_t transition (Debian 13,
	# Ubuntu 24.04): the first that exists.
	pick() { for p in "$@"; do apt-cache show "$p" >/dev/null 2>&1 && { echo "$p"; return; }; done; }
	apt-get install -y -q --no-install-recommends gcc libc6-dev pkg-config zstd tar \
	    curl ca-certificates libegl1 libgles2 libegl-mesa0 libgl1-mesa-dri libepoxy0 \
	    libdrm2 libfontconfig1 libfreetype6 libxkbcommon0 libxkbcommon-dev libexpat1 \
	    zlib1g fonts-dejavu-core "$(pick libpng16-16t64 libpng16-16)" \
	    "$(pick libasound2t64 libasound2)"
	;;
*fedora*|*rhel*)
	dnf install -y gcc pkgconf-pkg-config zstd tar curl ca-certificates mesa-libEGL \
	    mesa-libGLES mesa-dri-drivers libepoxy libdrm fontconfig freetype libxkbcommon \
	    libxkbcommon-devel libpng expat zlib alsa-lib dejavu-sans-fonts
	;;
*arch*)
	pacman -Syu --noconfirm --needed gcc pkgconf zstd tar curl ca-certificates mesa \
	    libepoxy libdrm fontconfig freetype2 libxkbcommon libpng expat zlib alsa-lib \
	    ttf-dejavu
	;;
*void*)
	xbps-install -Syu xbps
	xbps-install -Syu gcc pkg-config zstd tar curl ca-certificates mesa mesa-dri \
	    libepoxy libdrm fontconfig freetype libxkbcommon libxkbcommon-devel libpng \
	    expat zlib alsa-lib dejavu-fonts-ttf
	;;
*)
	echo "install-test-deps: don't know how to install packages on $PRETTY_NAME" >&2
	exit 1
	;;
esac
echo "install-test-deps: $PRETTY_NAME, $(getconf GNU_LIBC_VERSION)"
