# BAR Mobile Textures and the mobile maps: ASTC copies of DXT textures, built and
# deployed on the game host as the deploy user (docs/graphics.md, "BC textures on iPhone"). No root.
HOST ?= game-host
WORK ?= build/bar-astc
DEST ?= /opt/bar/data/games
MAPS ?= red_comet_remake_1.8 quicksilver_remake_1.24 fallendell_v4
# game-host has no 7z, so the maps are unpacked here (needs 7z) and copied over
LOCALSRC ?= /tmp/bar-mapsrc
ASTCENC_TAG ?= 5.7.1
BCDEC_COMMIT ?= 80859ed3b7afb1c527a2a99d70c61457bea72d0c
# The heavy steps run in the test slot on the host: capped, one at a time.
SLOT ?= $(BAR_DEPLOY_SLOT)

.PHONY: tools textures deploy maps deploy-maps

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

# Writes $(WORK)/out/bar-mobile-textures-<TEXTURES_VERSION>-<BAR_VERSION>.sdz
textures:
	scp build-textures $(HOST):$(WORK)/repo/content/astc/
	scp ../../game/mobile.conf $(HOST):$(WORK)/repo/game/
	ssh $(HOST) 'cd $(WORK) && $(SLOT) astc-textures -- python3 -I repo/content/astc/build-textures'

# The manifest lists every archive in games/, so phones fetch it on next launch.
deploy: textures
	ssh $(HOST) 'cp $$(python3 -I $(WORK)/repo/content/astc/build-textures | head -1) $(DEST)/ && chmod 640 $(DEST)/bar-mobile-textures-* && ls -l $(DEST)'

# Mobile maps: <map>_mobile.sdz in $(WORK)/out, from the maps in $(DEST)/../maps.
maps:
	rm -rf $(LOCALSRC) && mkdir -p $(LOCALSRC)/sd7
	for m in $(MAPS); do scp -q $(HOST):$(DEST)/../maps/$$m.sd7 $(LOCALSRC)/sd7/ \
	  && 7z x -y -o$(LOCALSRC)/x/$$m $(LOCALSRC)/sd7/$$m.sd7 > /dev/null || exit 1; done
	ssh $(HOST) 'rm -rf $(WORK)/mapsrc && mkdir -p $(WORK)/mapsrc'
	rsync -a $(LOCALSRC)/x/ $(HOST):$(WORK)/mapsrc/
	scp build-maps $(HOST):$(WORK)/repo/content/astc/
	ssh $(HOST) '$(SLOT) astc-maps -- python3 -I $(WORK)/repo/content/astc/build-maps --src $(WORK)/mapsrc'
	rm -rf $(LOCALSRC)

# The manifest lists every archive in maps/, so phones and PCs fetch them on next launch.
deploy-maps: maps
	ssh $(HOST) 'for m in $(MAPS); do cp $(WORK)/out/$${m}_mobile.sdz $(DEST)/../maps/ && chmod 640 $(DEST)/../maps/$${m}_mobile.sdz; done; ls -l $(DEST)/../maps'
