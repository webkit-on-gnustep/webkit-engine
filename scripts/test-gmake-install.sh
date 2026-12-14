#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# test-gmake-install.sh <domain>: the whole consumer path, as a GNUstep user
# would run it. With GNUstep.sh sourced: gmake install into <domain>, build
# tests/load-page.c against the installed engine with pkg-config, run it (a
# page must load and the helpers must come from that domain), then gmake
# uninstall and check nothing of the engine is left. CI runs it after
# utils/build-script --archive, which leaves the SDK gmake finds.
#
# Needs: GNUstep.sh sourced (gnustep-make), a C compiler, pkg-config.

set -eu

die() { echo "gmake-test: $*" >&2; exit 1; }

root=$(cd "$(dirname "$0")/.." && pwd)
domain=${1:?usage: test-gmake-install.sh SYSTEM|LOCAL|NETWORK|USER}
[ -n "${GNUSTEP_MAKEFILES:-}" ] || die "source GNUstep.sh first"
cc=${CC:-cc}
command -v "$cc" >/dev/null 2>&1 || cc=clang

libs=$(gnustep-config --variable=GNUSTEP_${domain}_LIBRARIES)
echo "gmake-test: $domain domain libraries: $libs"

cd "$root"
gmake
gmake install GNUSTEP_INSTALLATION_DOMAIN="$domain"
[ -f "$libs/wpe-webkit-2.0/webkit-engine.receipt" ] || die "no receipt in $libs/wpe-webkit-2.0"

work=$(mktemp -d "${TMPDIR:-/tmp}/webkit-engine-gmake.XXXXXX")
modules=$(cd "$libs/pkgconfig" && ls wpe-webkit-*.pc wpe-platform-headless-*.pc | sed 's/\.pc$//' | tr '\n' ' ')
# shellcheck disable=SC2086
flags=$(PKG_CONFIG_PATH=$libs/pkgconfig pkg-config --cflags --libs $modules) ||
	die "pkg-config can't resolve the installed engine: $modules"
# shellcheck disable=SC2086
"$cc" -o "$work/load-page" "$root/tests/load-page.c" $flags

out=$(LD_LIBRARY_PATH=$libs${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH} "$work/load-page" 2>&1) || true
printf '%s\n' "$out" | sed 's/^/  /'
printf '%s\n' "$out" | grep -qx 'load-page: ok' || die "no page loaded from the $domain domain"
printf '%s\n' "$out" | sed -n 's/^load-page: helper //p' | while IFS= read -r h; do
	case $h in
	"$libs"/wpe-webkit-2.0/*) ;;
	*) echo "gmake-test: helper $h isn't from $libs" >&2; exit 1 ;;
	esac
done

gmake uninstall GNUSTEP_INSTALLATION_DOMAIN="$domain"
left=$(find "$libs" -name 'libWPEWebKit*' -o -name 'wpe-webkit-*' -o -name 'wpe-platform-*' 2>/dev/null | head -5)
[ -z "$left" ] || die "uninstall left: $left"
echo "gmake-test: install, run and uninstall in the $domain domain: ok"
