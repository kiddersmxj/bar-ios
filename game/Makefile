# Build the BAR Mobile game archive, and copy it to a game host. See
# docs/mobile-game.md. Settings from local.conf at the repo root: the build needs no
# host; the deploy targets copy to BAR_DEPLOY_HOST (its BAR_DEPLOY_DATA/games) and
# refuse without one.
-include ../local.conf
HOST ?= $(BAR_DEPLOY_HOST)
DEST ?= $(BAR_DEPLOY_DATA)/games
need-host = @[ -n "$(HOST)" ] && [ -n "$(BAR_DEPLOY_DATA)" ] || { echo "no deploy host: set BAR_DEPLOY_HOST and BAR_DEPLOY_DATA in local.conf"; exit 2; }
# Where the ASTC overlay was built (content/astc WORK), on the host or here.
ASTC_OUT ?= $(if $(HOST),$$HOME/build/bar-astc/out,$(or $(BAR_BUILD_ROOT),$(HOME)/build/bar)-astc/out)
on = $(if $(HOST),ssh $(HOST) '$(1)',sh -c '$(1)')

.PHONY: build deploy overlay deploy-overlay overlay-any deploy-overlay-any

build:
	./build-archive

deploy: build
	$(need-host)
	ssh $(HOST) 'mkdir -p $(DEST) && chmod 2750 $(DEST)'
	rsync -t --chmod=F640 $$(./build-archive | head -1) $(HOST):$(DEST)/
	ssh $(HOST) 'ls -l $(DEST)'

# The touch overlay "Beyond All Reason <BAR> Touch" (docs/mobile-game.md, Touch
# overlay). OVERLAY_CHECKSUM is BAR's archive checksum, from the ASTC overlay's modinfo.
OVERLAY_CHECKSUM ?= $(shell $(call on,unzip -p $(ASTC_OUT)/bar-*-astc.sdz modinfo.lua) 2>/dev/null | grep -o '[0-9a-f]\{128\}' | head -1)

overlay:
	./build-archive --overlay --overlay-checksum "$(OVERLAY_CHECKSUM)"

deploy-overlay:
	$(need-host)
	f=$$(./build-archive --overlay --overlay-checksum "$(OVERLAY_CHECKSUM)" | head -1) && rsync -t --chmod=F640 $$f $(HOST):$(DEST)/
	ssh $(HOST) 'ls -l $(DEST)'

# The touch overlay for any BAR build, "Beyond All Reason Touch" (bar-touch.sdz;
# docs/mobile-game.md, Touch overlay for any build). It needs a rapid index and BAR's
# package (about 1 MB) for the MD5s of the BAR files the overrides replace: from the
# host's data, or with no host from DATA (an engine write dir holding BAR).
DATA ?= $(if $(HOST),$(BAR_DEPLOY_DATA),$(or $(BAR_BUILD_ROOT),$(HOME)/build/bar)/data)
INDEX ?= ../build/bar-index

$(INDEX):
	mkdir -p $(INDEX)
	rsync -a $(if $(HOST),$(HOST):)$(DATA)/rapid $(if $(HOST),$(HOST):)$(DATA)/packages $(INDEX)/

overlay-any: $(INDEX)
	./build-archive --any-build --data $(INDEX)

deploy-overlay-any: $(INDEX)
	$(need-host)
	f=$$(./build-archive --any-build --data $(INDEX) | head -1) && rsync -t --chmod=F640 $$f $(HOST):$(DEST)/
	ssh $(HOST) 'ls -l $(DEST)'
