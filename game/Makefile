# Build the BAR Mobile game archive and copy it to the host. Runs as the deploy user;
# no root (the deploy user owns /opt/bar). See docs/mobile-game.md.
HOST ?= game-host
DEST ?= /opt/bar/data/games

.PHONY: build deploy overlay deploy-overlay overlay-any deploy-overlay-any

build:
	./build-archive

deploy: build
	ssh $(HOST) 'mkdir -p $(DEST) && chmod 2750 $(DEST)'
	rsync -t --chmod=F640 $$(./build-archive | head -1) $(HOST):$(DEST)/
	ssh $(HOST) 'ls -l $(DEST)'

# The touch overlay "Beyond All Reason <BAR> Touch" (docs/mobile-game.md, Touch
# overlay). OVERLAY_CHECKSUM is BAR's archive checksum, from the ASTC overlay's modinfo.
OVERLAY_CHECKSUM ?= $(shell ssh $(HOST) 'unzip -p $$HOME/build/bar-astc/out/bar-*-astc.sdz modinfo.lua' 2>/dev/null | grep -o '[0-9a-f]\{128\}' | head -1)

overlay:
	./build-archive --overlay --overlay-checksum "$(OVERLAY_CHECKSUM)"

deploy-overlay:
	f=$$(./build-archive --overlay --overlay-checksum "$(OVERLAY_CHECKSUM)" | head -1) && rsync -t --chmod=F640 $$f $(HOST):$(DEST)/
	ssh $(HOST) 'ls -l $(DEST)'

# The touch overlay for any BAR build, "Beyond All Reason Touch" (bar-touch.sdz;
# docs/mobile-game.md, Touch overlay for any build). It needs the host's rapid index and
# BAR's package (about 1 MB) for the MD5s of the BAR files the overrides replace.
INDEX ?= ../build/bar-index

$(INDEX):
	mkdir -p $(INDEX)
	rsync -a $(HOST):/opt/bar/data/rapid $(HOST):/opt/bar/data/packages $(INDEX)/

overlay-any: $(INDEX)
	./build-archive --any-build --data $(INDEX)

deploy-overlay-any: $(INDEX)
	f=$$(./build-archive --any-build --data $(INDEX) | head -1) && rsync -t --chmod=F640 $$f $(HOST):$(DEST)/
	ssh $(HOST) 'ls -l $(DEST)'
