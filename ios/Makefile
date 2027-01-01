# The iOS engine build (build-engine.sh), from this directory:
#   make engine                   every step; STEPS="deps engines" runs only those
#   make engine FORCE=1           redo steps that are already done
# Settings come from ../local.conf. With BAR_MAC set, the build scripts and patches go
# to that Mac with rsync and the build runs there over ssh, into its BAR_BUILD_ROOT;
# with BAR_MAC empty it runs here, which must be an Apple Silicon Mac.
-include ../local.conf
ROOT := $(abspath ..)
# On the Mac: BAR_BUILD_ROOT/src, or build/bar/src under its home by default.
REMOTE := $(if $(BAR_BUILD_ROOT),$(BAR_BUILD_ROOT),build/bar)/src
# Settings given to make (or in local.conf) reach the Mac side as the environment.
ENV := $(if $(FORCE),FORCE=$(FORCE)) $(foreach v,BAR_BUILD_ROOT BAR_WRAP BAR_BUNDLE_ID,$(if $($(v)),$(v)=$($(v))))

.PHONY: engine push
ifeq ($(BAR_MAC),)
engine:
	$(ENV) ./build-engine.sh $(STEPS)
else
push:
	ssh $(BAR_MAC) 'mkdir -p $(REMOTE)/ios $(REMOTE)/patches'
	rsync -a --delete --include '*.sh' --include sim-spring-headless --include 'mesa/***' --exclude '*' ./ $(BAR_MAC):$(REMOTE)/ios/
	rsync -a --delete $(ROOT)/patches/ $(BAR_MAC):$(REMOTE)/patches/
	rsync -a $(ROOT)/local.conf $(BAR_MAC):$(REMOTE)/ 2>/dev/null || ssh $(BAR_MAC) 'rm -f $(REMOTE)/local.conf'

engine: push
	ssh $(BAR_MAC) '$(ENV) $(REMOTE)/ios/build-engine.sh $(STEPS)'
endif
