# BAR Mobile Textures: ASTC copies of BAR's DXT textures, built and deployed on
# the game host as the deploy user (docs/graphics.md, "BC textures on iPhone"). No root.
HOST ?= game-host
WORK ?= build/bar-astc
DEST ?= /opt/bar/data/games
ASTCENC_TAG ?= 5.7.1
BCDEC_COMMIT ?= 80859ed3b7afb1c527a2a99d70c61457bea72d0c

.PHONY: tools textures deploy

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
	ssh $(HOST) 'cd $(WORK) && python3 -I repo/content/astc/build-textures'

# The manifest lists every archive in games/, so phones fetch it on next launch.
deploy: textures
	ssh $(HOST) 'cp $$(python3 -I $(WORK)/repo/content/astc/build-textures | head -1) $(DEST)/ && chmod 640 $(DEST)/bar-mobile-textures-* && ls -l $(DEST)'
