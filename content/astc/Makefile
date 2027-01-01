# Texture overlays: ASTC copies of the DXT textures of BAR and of each map
# (docs/graphics.md, "Cross-play textures"). No root. Phones load them beside the
# original archives; PCs never do. Settings from local.conf at the repo root.
# With BAR_DEPLOY_HOST empty everything builds here, from BAR's data in DATA; with it
# set, the build runs on that host (its BAR_DEPLOY_DATA) and the deploy targets copy
# the overlays into its games/. The deploy targets refuse without a host.
-include ../../local.conf
HOST ?= $(BAR_DEPLOY_HOST)
# BAR's data (an engine write dir: rapid/, packages/, pool/, maps/) where the build runs.
DATA ?= $(if $(HOST),$(BAR_DEPLOY_DATA),$(or $(BAR_BUILD_ROOT),$(HOME)/build/bar)/data)
DEST ?= $(DATA)/games
WORK ?= $(if $(HOST),build/bar-astc,$(or $(BAR_BUILD_ROOT),$(HOME)/build/bar)-astc)
MAPS ?= red_comet_remake_1.8 quicksilver_remake_1.24 fallendell_v4
# The maps are unpacked here (needs 7z, not in /tmp: tmpfs) and copied to the host
LOCALSRC ?= $(or $(BAR_BUILD_ROOT),$(HOME)/build/bar)-scratch/astc-mapsrc
ASTCENC_TAG ?= 5.7.1
BCDEC_COMMIT ?= 80859ed3b7afb1c527a2a99d70c61457bea72d0c
# The heavy steps run under this prefix on the host (BAR_DEPLOY_SLOT), e.g. a capped
# slot. It is given the step's name, then -- and the command.
SLOT ?= $(if $(HOST),$(BAR_DEPLOY_SLOT))
slot = $(if $(SLOT),$(SLOT) $(1) --)
# $(call on,CMD): CMD on the host, or here. $(at): the copy prefix for the host.
on = $(if $(HOST),ssh $(HOST) '$(1)',sh -c '$(1)')
at = $(if $(HOST),$(HOST):)
need-host = @[ -n "$(HOST)" ] || { echo "no deploy host: set BAR_DEPLOY_HOST (and BAR_DEPLOY_DATA) in local.conf"; exit 2; }
# The ISA astcenc builds for and the flags ddsastc needs, by the build machine's CPU.
ISA = case $$(uname -m) in x86_64) I=AVX2 F="-mavx2 -mf16c -mpopcnt -msse4.1" L=avx2 ;; *) I=NEON F= L=neon ;; esac

.PHONY: tools textures deploy textures-any deploy-any maps deploy-maps

# astcenc (library only) and bcdec, pinned, then the converter.
tools:
	$(call on,mkdir -p $(WORK)/src $(WORK)/repo/content/astc $(WORK)/repo/game)
	rsync -t ddsastc.cpp $(at)$(WORK)/
	$(call on,cd $(WORK) && $(ISA) \
	  && { [ -d src/astc-encoder ] || git clone -q --depth 1 --branch $(ASTCENC_TAG) https://github.com/ARM-software/astc-encoder src/astc-encoder; } \
	  && { [ -d src/bcdec ] || { git clone -q https://github.com/iOrange/bcdec src/bcdec && git -C src/bcdec checkout -q $(BCDEC_COMMIT); }; } \
	  && cmake -S src/astc-encoder -B astcenc-build -DCMAKE_BUILD_TYPE=Release -DASTCENC_ISA_$$I=ON -DASTCENC_CLI=OFF -DASTCENC_UNITTEST=OFF > /dev/null \
	  && make -C astcenc-build -j4 > /dev/null \
	  && c++ -O2 -std=c++17 $$F -Isrc/bcdec -Isrc/astc-encoder/Source \
	       -o ddsastc ddsastc.cpp astcenc-build/Source/libastcenc-$$L-static.a -lpthread)

# Writes $(WORK)/out/bar-<BAR_VERSION>-astc.sdz, the overlay "Beyond All Reason <BAR_VERSION> ASTC"
textures:
	rsync -t build-textures $(at)$(WORK)/repo/content/astc/
	rsync -t ../../game/mobile.conf $(at)$(WORK)/repo/game/
	$(call on,cd $(WORK) && $(call slot,astc-textures) python3 -I repo/content/astc/build-textures --data $(DATA) --ddsastc ./ddsastc --cache ./cache --out ./out)

# The manifest lists every archive in games/, so phones fetch it on next launch.
deploy: textures
	$(need-host)
	ssh $(HOST) 'cd $(WORK) && f=$$(python3 -I repo/content/astc/build-textures --data $(DATA) --ddsastc ./ddsastc --cache ./cache --out ./out | head -1) && b=$$(basename $$f) && cp $$f $(DEST)/.$$b.tmp && chmod 640 $(DEST)/.$$b.tmp && mv $(DEST)/.$$b.tmp $(DEST)/$$b && ls -l $(DEST)'

# The texture overlay for any BAR build, "Beyond All Reason ASTC" (bar-astc.sdz): every
# texture keyed by the MD5 of the DXT file it was made from. Same cache as above.
textures-any:
	rsync -t build-textures $(at)$(WORK)/repo/content/astc/
	rsync -t ../../game/mobile.conf $(at)$(WORK)/repo/game/
	$(call on,cd $(WORK) && $(call slot,astc-textures) python3 -I repo/content/astc/build-textures --data $(DATA) --ddsastc ./ddsastc --cache ./cache --out ./out --any-build)

deploy-any: textures-any
	$(need-host)
	ssh $(HOST) 'cd $(WORK) && f=$$(python3 -I repo/content/astc/build-textures --data $(DATA) --ddsastc ./ddsastc --cache ./cache --out ./out --any-build | head -1) && b=$$(basename $$f) && cp $$f $(DEST)/.$$b.tmp && chmod 640 $(DEST)/.$$b.tmp && mv $(DEST)/.$$b.tmp $(DEST)/$$b && ls -l $(DEST)'

# Map overlays: <map>_astc.sdz in $(WORK)/out, from the maps in $(DATA)/maps.
maps:
	rm -rf $(LOCALSRC) && mkdir -p $(LOCALSRC)/sd7
	for m in $(MAPS); do rsync -t $(at)$(DATA)/maps/$$m.sd7 $(LOCALSRC)/sd7/ \
	  && 7z x -y -o$(LOCALSRC)/x/$$m $(LOCALSRC)/sd7/$$m.sd7 > /dev/null || exit 1; done
	$(call on,rm -rf $(WORK)/mapsrc && mkdir -p $(WORK)/mapsrc $(WORK)/repo/content/astc)
	rsync -a $(LOCALSRC)/x/ $(at)$(WORK)/mapsrc/
	rsync -t build-maps $(at)$(WORK)/repo/content/astc/
	$(call on,cd $(WORK) && $(call slot,astc-maps) python3 -I repo/content/astc/build-maps --src mapsrc --archives $(DATA)/maps --ddsastc ./ddsastc --cache ./mapcache --out ./out)
	rm -rf $(LOCALSRC)

# Overlays go in games/ (they are modinfo archives, not maps); the manifest lists
# every archive there, so phones fetch them on next launch.
deploy-maps: maps
	$(need-host)
	ssh $(HOST) 'for m in $(MAPS); do cp $(WORK)/out/$${m}_astc.sdz $(DEST)/ && chmod 640 $(DEST)/$${m}_astc.sdz; done; ls -l $(DEST)'
