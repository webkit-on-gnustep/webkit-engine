#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# sdk-install.sh <libraries> <headers> <real libraries> <real headers> <domain>:
# what `gmake install` does. Copy the staged SDK's Libraries/ and Headers/
# into the domain's folders and point its pkg-config files at them.
#
#   <libraries>, <headers>        where to copy (DESTDIR included)
#   <real libraries/headers>      the same folders as programs will see them
#                                 (no DESTDIR); written into the .pc files
#
# Writes the list of installed files (real paths) to
# <libraries>/wpe-webkit-2.0/webkit-engine.receipt, which gmake uninstall
# reads. An engine installed earlier in the same domain is removed first, by
# its own receipt, so no stale files are left.

set -eu

say() { echo "webkit-engine: $*"; }
die() { echo "webkit-engine: $*" >&2; exit 1; }

libs=${1:?} headers=${2:?} real_libs=${3:?} real_headers=${4:?} domain=${5:-}
stage=${STAGE:?}
[ -f "$stage/STAGED" ] || die "nothing staged; run gmake first"
sdk=$(sed -n 's/^SDK=//p' "$stage/STAGED")
[ -d "$sdk/Libraries" ] || die "the staged SDK at $sdk is gone; run gmake again"
placeholder=$(sed -n "s/^CONFIGURE_PREFIX='\(.*\)'$/\1/p" "$sdk/Documentation/BUILD-INFO")
[ -n "$placeholder" ] || die "the staged SDK's BUILD-INFO has no CONFIGURE_PREFIX"

receipt=$libs/wpe-webkit-2.0/webkit-engine.receipt
destdir=${libs%"$real_libs"}
if [ -f "$receipt" ]; then
	say "replacing the engine installed earlier in this domain"
	"$(dirname "$0")/sdk-uninstall.sh" "$libs" "$destdir"
fi

say "installing $(basename "$sdk") into the ${domain:-chosen} domain"
say "  libraries: $real_libs"
say "  headers:   $real_headers"
mkdir -p "$libs" "$headers"
(cd "$sdk/Libraries" && tar -cf - .) | (cd "$libs" && tar -xpf -)
(cd "$sdk/Headers" && tar -cf - .) | (cd "$headers" && tar -xpf -)

# pkg-config files: the configure placeholder becomes the domain's folders.
prefix=$(dirname "$real_libs")
for pc in "$libs"/pkgconfig/wpe-*.pc; do
	[ -f "$pc" ] || continue
	sed -e "s#$placeholder/Libraries#$real_libs#g" \
	    -e "s#$placeholder/Headers#$real_headers#g" \
	    -e "s#$placeholder#$prefix#g" "$pc" >"$pc.new"
	mv "$pc.new" "$pc"
done

# The receipt: every installed file and link, as programs see it.
{
	(cd "$sdk/Libraries" && find . \( -type f -o -type l \) | sed "s#^\./#$real_libs/#")
	(cd "$sdk/Headers" && find . \( -type f -o -type l \) | sed "s#^\./#$real_headers/#")
	echo "$real_libs/wpe-webkit-2.0/webkit-engine.receipt"
} | sort >"$receipt"
say "installed $(wc -l <"$receipt" | tr -d ' ') files; gmake uninstall removes them"

case $domain in
SYSTEM|"") ;;
*)
	say "note: programs find the engine's library in $real_libs only when"
	say "  that folder is on the dynamic linker's search path (GNUstep.sh adds the"
	say "  domains' Libraries to LD_LIBRARY_PATH)."
	;;
esac
