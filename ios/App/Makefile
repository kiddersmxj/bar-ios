# The iOS app in the iOS Simulator. Run from ios/App. Settings come from local.conf at
# the repo root (local.conf.example); with BAR_MAC set, the sources are copied to that
# Mac over ssh and built there, otherwise they build on this Mac in place.
#   make build                        build for the simulator
#   make device                       build for an iPhone, signed for BAR_TEAM_ID, and
#                                     install on BAR_TEST_DEVICE when set
#                                     (UNSIGNED=1: compile and link only; DRY_RUN=1)
#   make ipa [IPA_BUNDLE_ID=id]       an unsigned prebuilt app without BAR's art, for
#                                     sideloading (experimental, docs/building.md), to
#                                     build/Bar.ipa here
#   make sim                          install on the simulator
#   make seed                         copy a game content folder into the app: the
#                                     build Mac's BAR_BUILD_ROOT/content-test, e.g.
#                                     bar-content-sync --dest output
#   make run ARGS="-BarName tester"   launch in the simulator
#   make perf DEVICE=<udid> NAME=<run> performance run on a phone, prints GO or NO-GO
ROOT = ../..
-include $(ROOT)/local.conf
MAC ?= $(BAR_MAC)
ENGINE ?= gfx
# The build root on the machine that builds; a relative path is under its home.
BROOT = $(or $(BAR_BUILD_ROOT),$(if $(MAC),build/bar,$(HOME)/build/bar))
REMOTE = $(BROOT)/ios/app-src
# $(call on,CMD): CMD on the build Mac. $(call app,SCRIPT ARGS): an app script from
# the copy there, or from this checkout. $(at): the rsync prefix for the build Mac.
on = $(if $(MAC),ssh $(MAC) '$(1)',$(1))
# APP_OUT and SIM_DEVICE pass through (a build and a Simulator of one's own), and
# UNSIGNED and DRY_RUN for make device.
# BAR_ART_AT_RUNTIME from the command line too, IPA_BUNDLE_ID for make ipa.
pass = $(if $(APP_OUT),APP_OUT=$(APP_OUT) )$(if $(SIM_DEVICE),SIM_DEVICE=$(SIM_DEVICE) )$(if $(UNSIGNED),UNSIGNED=$(UNSIGNED) )$(if $(DRY_RUN),DRY_RUN=$(DRY_RUN) )$(if $(BAR_ART_AT_RUNTIME),BAR_ART_AT_RUNTIME=$(BAR_ART_AT_RUNTIME) )$(if $(IPA_BUNDLE_ID),IPA_BUNDLE_ID=$(IPA_BUNDLE_ID) )
app = $(if $(MAC),ssh $(MAC) '$(pass)$(REMOTE)/ios/App/scripts/$(1)',$(pass)scripts/$(1))
at = $(if $(MAC),$(MAC):)

.PHONY: push build device ipa sim seed run perf
push:
	@# The commit the build comes from; an export without .git keeps the one written into it.
	@c=$$(git -C $(ROOT) describe --always --dirty 2>/dev/null) && echo "$$c" > .source-commit || [ -s .source-commit ] || echo unknown > .source-commit
ifneq ($(MAC),)
	ssh $(MAC) 'mkdir -p $(REMOTE)/ios $(REMOTE)/config'
	rsync -a --delete --exclude /build --exclude Bar.xcodeproj --exclude 'Config/*.generated.xcconfig' --exclude Resources/Local.generated.xcassets ./ $(MAC):$(REMOTE)/ios/App/
	@# --copy-unsafe-links: CAstc links ddsastc.cpp from content/astc.
	rsync -a --delete --copy-unsafe-links --exclude .build $(ROOT)/ios/BarContent/ $(MAC):$(REMOTE)/ios/BarContent/
	rsync -a --delete $(ROOT)/config/phone/ $(MAC):$(REMOTE)/config/phone/
	@# The settings go with the copy; with no local.conf here, none there either.
	if [ -f $(ROOT)/local.conf ]; then rsync -a $(ROOT)/local.conf $(MAC):$(REMOTE)/local.conf; else ssh $(MAC) 'rm -f $(REMOTE)/local.conf'; fi
	@# An icon of one's own (BAR_APP_ICON) goes beside the copy's settings, named there.
	$(if $(BAR_APP_ICON),rsync -a $(if $(filter /%,$(BAR_APP_ICON)),$(BAR_APP_ICON),$(ROOT)/$(BAR_APP_ICON)) $(MAC):$(REMOTE)/app-icon.png && ssh $(MAC) "sed -i '' 's|^BAR_APP_ICON=.*|BAR_APP_ICON=app-icon.png|' $(REMOTE)/local.conf")
	@# The Touch overlay the app bundles is built from these (scripts/touch-overlay.sh).
	rsync -a --delete $(ROOT)/widgets/ $(MAC):$(REMOTE)/widgets/
	rsync -a --delete $(ROOT)/game/ $(MAC):$(REMOTE)/game/
endif

build: push
	$(call app,build.sh sim)

device: push
	$(call app,build.sh device)

# The .ipa is made in the build output (APP_OUT, default BROOT/ios/app-build) and
# copied here.
IPA_FROM = $(or $(APP_OUT),$(BROOT)/ios/app-build)/Bar.ipa
ipa: push
	$(call app,build.sh ipa)
	mkdir -p build
	$(if $(MAC),rsync -a $(MAC):$(IPA_FROM) build/Bar.ipa,cp $(IPA_FROM) build/Bar.ipa)
	@echo "build/Bar.ipa"

sim:
	$(call app,sim.sh install)

seed:
	$(call app,sim.sh seed)

run:
	$(call app,sim.sh launch $(ARGS))

# Performance run (docs/building.md): the bench widget, the reference
# demo and the scripts go to $(BROOT)/ios/perf on the build Mac; nothing in app-src
# changes. DEVICE=<udid> for a phone, or SIM=<simulator name>. MODE=live joins a BARb
# game on a test host instead of replaying the demo.
PERF = $(BROOT)/ios/perf
perf:
	@[ -n "$(NAME)" ] && [ -n "$(DEVICE)$(SIM)" ] || { echo "usage: make perf DEVICE=<udid> NAME=<run> [MODE=live] [HUD=1]"; exit 1; }
	$(call on,mkdir -p $(PERF)/assets $(PERF)/bin)
	rsync -a $(ROOT)/widgets/perf_bench.lua $(ROOT)/fixtures/demos/$(or $(DEMO),redcomet-mobile-barb-mobile012.sdfz) $(at)$(PERF)/assets/
	rsync -a scripts/perf-run.sh scripts/perf-report.py $(wildcard scripts/testhost.sh) $(at)$(PERF)/bin/
	@$(call on,$(if $(DEVICE),DEVICE=$(DEVICE)) $(if $(SIM),SIM=$(SIM)) $(if $(MODE),MODE=$(MODE)) $(if $(HUD),HUD=$(HUD)) $(if $(FIGHT),FIGHT=$(FIGHT)) $(if $(OVERVIEW),OVERVIEW=$(OVERVIEW)) $(if $(BASE),BASE=$(BASE)) $(if $(DEMO),DEMO=$(DEMO)) $(if $(SEGS),SEGS="$(SEGS)") $(if $(MVKPERF),MVKPERF=$(MVKPERF)) \
	  BUNDLE=$(or $(BAR_BUNDLE_ID),com.example.bar) PERF_DIR=$(PERF) \
	  $(if $(and $(SIM),$(BAR_WRAP)),$(BAR_WRAP) sim-game -- env BAR_WRAPPED=1) \
	  $(PERF)/bin/perf-run.sh $(NAME))
