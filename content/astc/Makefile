# Texture overlays: ASTC copies of the DXT textures of BAR and of each map, built and
# deployed on the game host as the deploy user (docs/graphics.md, "Cross-play textures"). No root.
# Phones load them beside the original archives; PCs never do.
HOST ?= game-host
WORK ?= build/bar-astc
DEST ?= /opt/bar/data/games
MAPS ?= red_comet_remake_1.8 quicksilver_remake_1.24 fallendell_v4
# game-host has no 7z, so the maps are unpacked here (needs 7z, not in /tmp: tmpfs) and copied over
LOCALSRC ?= $(HOME)/build/bar-scratch/astc-mapsrc
ASTCENC_TAG ?= 5.7.1
BCDEC_COMMIT ?= 80859ed3b7afb1c527a2a99d70c61457bea72d0c
# The heavy steps run in the test slot on the host: capped, one at a time.
SLOT ?= $(BAR_DEPLOY_SLOT)

.PHONY: tools textures deploy textures-any deploy-any maps deploy-maps

# astcenc (library only) and bcdec, pinned, then the converter.
tools:
	ssh $(HOST) 'mkdir -p $(WORK)/src $(WORK)/repo/content/astc $(WORK)/repo/game'
	scp ddsastc.cpp $(HOST):$(WORK)/
	ssh $(HOST) 'cd $(WORK) \
	  && { [ -d src/astc-encoder ] || git clone -q --depth 1 --branch $(ASTCENC_TAG) https://github.com/ARM-software/astc-encoder src/astc-encoder; } \
	  && { [ -d src/bcdec ] || { git clone -q https://github.com/iOrange/bcdec src/bcdec && git -C src/bcdec checkout -q $(BCDEC_COMMIT); }; } \
	  && cmake -S src/astc-encoder -B astcenc-build -DCMAKE_BUILD_TYPE=Release -DASTCENC_ISA_AVX2=ON -DASTCENC_CLI=OFF -DASTCENC_UNITTEST=OFF > /dev/null \
	  && make -C astcenc-build -j4 > /dev/null \
	  && g++ -O2 -std=c++17 -mavx2 -mf16c -mpopcnt -msse4.1 -Isrc/bcdec -Isrc/astc-encoder/Source \
	       -o ddsastc ddsastc.cpp astcenc-build/Source/libastcenc-avx2-static.a -lpthread'

# Writes $(WORK)/out/bar-<BAR_VERSION>-astc.sdz, the overlay "Beyond All Reason <BAR_VERSION> ASTC"
textures:
	scp build-textures $(HOST):$(WORK)/repo/content/astc/
	scp ../../game/mobile.conf $(HOST):$(WORK)/repo/game/
	ssh $(HOST) 'cd $(WORK) && $(SLOT) astc-textures -- python3 -I repo/content/astc/build-textures'

# The manifest lists every archive in games/, so phones fetch it on next launch.
deploy: textures
	ssh $(HOST) 'f=$$(python3 -I $(WORK)/repo/content/astc/build-textures | head -1) && b=$$(basename $$f) && cp $$f $(DEST)/.$$b.tmp && chmod 640 $(DEST)/.$$b.tmp && mv $(DEST)/.$$b.tmp $(DEST)/$$b && ls -l $(DEST)'

# The texture overlay for any BAR build, "Beyond All Reason ASTC" (bar-astc.sdz): every
# texture keyed by the MD5 of the DXT file it was made from. Same cache as above.
textures-any:
	scp build-textures $(HOST):$(WORK)/repo/content/astc/
	scp ../../game/mobile.conf $(HOST):$(WORK)/repo/game/
	ssh $(HOST) 'cd $(WORK) && $(SLOT) astc-textures -- python3 -I repo/content/astc/build-textures --any-build'

deploy-any: textures-any
	ssh $(HOST) 'f=$$(python3 -I $(WORK)/repo/content/astc/build-textures --any-build | head -1) && b=$$(basename $$f) && cp $$f $(DEST)/.$$b.tmp && chmod 640 $(DEST)/.$$b.tmp && mv $(DEST)/.$$b.tmp $(DEST)/$$b && ls -l $(DEST)'

# Map overlays: <map>_astc.sdz in $(WORK)/out, from the maps in $(DEST)/../maps.
maps:
	rm -rf $(LOCALSRC) && mkdir -p $(LOCALSRC)/sd7
	for m in $(MAPS); do scp -q $(HOST):$(DEST)/../maps/$$m.sd7 $(LOCALSRC)/sd7/ \
	  && 7z x -y -o$(LOCALSRC)/x/$$m $(LOCALSRC)/sd7/$$m.sd7 > /dev/null || exit 1; done
	ssh $(HOST) 'rm -rf $(WORK)/mapsrc && mkdir -p $(WORK)/mapsrc'
	rsync -a $(LOCALSRC)/x/ $(HOST):$(WORK)/mapsrc/
	scp build-maps $(HOST):$(WORK)/repo/content/astc/
	ssh $(HOST) '$(SLOT) astc-maps -- python3 -I $(WORK)/repo/content/astc/build-maps --src $(WORK)/mapsrc'
	rm -rf $(LOCALSRC)

# Overlays go in games/ (they are modinfo archives, not maps); the manifest lists
# every archive there, so phones fetch them on next launch.
deploy-maps: maps
	ssh $(HOST) 'for m in $(MAPS); do cp $(WORK)/out/$${m}_astc.sdz $(DEST)/ && chmod 640 $(DEST)/$${m}_astc.sdz; done; ls -l $(DEST)'
