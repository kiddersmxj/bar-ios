# Build the BAR Mobile game archive and copy it to the host. Runs as the deploy user;
# no root (the deploy user owns /opt/bar). See docs/mobile-game.md.
HOST ?= game-host
DEST ?= /opt/bar/data/games

.PHONY: build deploy

build:
	./build-archive

deploy: build
	ssh $(HOST) 'mkdir -p $(DEST) && chmod 2750 $(DEST)'
	rsync -t --chmod=F640 $$(./build-archive | head -1) $(HOST):$(DEST)/
	ssh $(HOST) 'ls -l $(DEST)'
