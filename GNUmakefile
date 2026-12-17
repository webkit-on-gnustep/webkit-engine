# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# webkit-engine for GNUstep: install the engine SDK into a GNUstep domain, like
# any GNUstep package. Building the SDK is utils/build-script's job; this
# builds nothing. See docs/SDK.md.
#
#   . GNUstep.sh          (where your layout puts it)
#   gmake                 check this system, find or download the SDK for it,
#                         verify it and stage it in obj/
#   gmake install         install it into the domain GNUstep.sh selects
#                         (LOCAL unless GNUSTEP_INSTALLATION_DOMAIN says)
#   gmake uninstall       remove exactly what install put there
#   gmake clean           clean obj/ (never out/, where builds live)
#
# Variables:
#   SDK=path.tar.zst      use this SDK instead of looking for one
#   NO_DOWNLOAD=yes       never download (packagers building offline)
#   ENGINE_RELEASE=name   the release to download from (default: continuous)
#   WEBKIT_ENGINE_PLATFORM=p  stage platform p's SDK (freebsd15-amd64...)
#                         instead of this system's
#   SDK_ARCH_DIR=dir      install into <domain>/Library/Libraries/<dir> and
#                         Library/Headers/<dir> (e.g. x86_64-freebsd/ng-gnu-gnu),
#                         the SDK whole, so one domain can hold one engine per
#                         architecture. Unset (the default): Libraries and
#                         Headers themselves. NextBSD's Software.app sets it
#                         for its universal installs; nothing else needs it.

ifeq ($(GNUSTEP_MAKEFILES),)
  GNUSTEP_MAKEFILES := $(shell gnustep-config --variable=GNUSTEP_MAKEFILES 2>/dev/null)
endif
ifeq ($(GNUSTEP_MAKEFILES),)
  $(error GNUstep isn't set up in this shell: source GNUstep.sh first, for example ". /System/Library/Makefiles/GNUstep.sh")
endif

PACKAGE_NAME = webkit-engine
ENGINE_RELEASE ?= continuous

include $(GNUSTEP_MAKEFILES)/empty.make

ENGINE_STAGE = $(CURDIR)/obj/webkit-engine

# Where install puts the SDK: the domain's Libraries and Headers, or a folder
# in them with SDK_ARCH_DIR. The scripts take these paths as they are.
ENGINE_SUB = $(if $(SDK_ARCH_DIR),/$(SDK_ARCH_DIR))

after-all::
	@SDK="$(SDK)" NO_DOWNLOAD="$(NO_DOWNLOAD)" ENGINE_RELEASE="$(ENGINE_RELEASE)" \
	  STAGE="$(ENGINE_STAGE)" ./scripts/sdk-stage.sh

after-install::
	@STAGE="$(ENGINE_STAGE)" ./scripts/sdk-install.sh \
	  "$(GNUSTEP_LIBRARIES)$(ENGINE_SUB)" "$(GNUSTEP_HEADERS)$(ENGINE_SUB)" \
	  "$(GNUSTEP_$(GNUSTEP_INSTALLATION_DOMAIN)_LIBRARIES)$(ENGINE_SUB)" \
	  "$(GNUSTEP_$(GNUSTEP_INSTALLATION_DOMAIN)_HEADERS)$(ENGINE_SUB)" \
	  "$(GNUSTEP_INSTALLATION_DOMAIN)"

after-uninstall::
	@./scripts/sdk-uninstall.sh "$(GNUSTEP_LIBRARIES)$(ENGINE_SUB)" "$(MAYBE_DESTDIR)"
