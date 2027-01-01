# The iOS app in the Simulator on mac-host. Run from ios/App on the laptop.
#   make build                        copy the sources to the Mac and build for the simulator
#   make sim                          install on the simulator
#   make seed                         copy the Mac's content test dir into the app
#   make run ARGS="-BarName tester"      launch in the simulator
#   make perf DEVICE=<udid> NAME=<run> performance run on a phone, prints GO or NO-GO
# iPhone builds go through a separate release step (docs/ios-app.md).
MAC ?= mac-host
ENGINE ?= gfx
REMOTE = build/bar/ios/app-src
ROOT = ../..

.PHONY: push build sim seed run perf
push:
	@# The commit the build comes from; an export without .git keeps the one written into it.
	@c=$$(git -C $(ROOT) describe --always --dirty 2>/dev/null) && echo "$$c" > .source-commit || [ -s .source-commit ] || echo unknown > .source-commit
	ssh $(MAC) 'mkdir -p $(REMOTE)/ios $(REMOTE)/config'
	rsync -a --delete --exclude Bar.xcodeproj --exclude Config/Engine.generated.xcconfig --exclude signing.env ./ $(MAC):$(REMOTE)/ios/App/
	rsync -a --delete --exclude .build $(ROOT)/ios/BarContent/ $(MAC):$(REMOTE)/ios/BarContent/
	rsync -a --delete $(ROOT)/config/phone/ $(MAC):$(REMOTE)/config/phone/
	@# The Touch overlay the app bundles is built from these (scripts/touch-overlay.sh).
	rsync -a --delete $(ROOT)/widgets/ $(MAC):$(REMOTE)/widgets/
	rsync -a --delete $(ROOT)/game/ $(MAC):$(REMOTE)/game/

build: push
	ssh $(MAC) '$(REMOTE)/ios/App/scripts/build.sh sim'

sim:
	ssh $(MAC) '$(REMOTE)/ios/App/scripts/sim.sh install'

seed:
	ssh $(MAC) '$(REMOTE)/ios/App/scripts/sim.sh seed'

run:
	ssh $(MAC) '$(REMOTE)/ios/App/scripts/sim.sh launch $(ARGS)'

# Performance run (docs/ios-app.md, Performance runs): the bench widget, the reference
# demo and the two scripts go to ~/build/bar/ios/perf on the Mac; nothing in app-src
# changes. DEVICE=<udid> for a phone, or SIM=<simulator name>. MODE=live joins a BARb
# game on game-host instead of replaying the demo.
PERF = build/bar/ios/perf
perf:
	@[ -n "$(NAME)" ] && [ -n "$(DEVICE)$(SIM)" ] || { echo "usage: make perf DEVICE=<udid> NAME=<run> [MODE=live] [HUD=1]"; exit 1; }
	ssh $(MAC) 'mkdir -p $(PERF)/assets $(PERF)/bin'
	rsync -a $(ROOT)/widgets/perf_bench.lua $(ROOT)/fixtures/demos/$(or $(DEMO),redcomet-mobile-barb-mobile012.sdfz) $(MAC):$(PERF)/assets/
	rsync -a scripts/perf-run.sh scripts/perf-report.py $(MAC):$(PERF)/bin/
	@ssh $(MAC) '$(if $(DEVICE),DEVICE=$(DEVICE)) $(if $(SIM),SIM=$(SIM)) $(if $(MODE),MODE=$(MODE)) $(if $(HUD),HUD=$(HUD)) $(if $(FIGHT),FIGHT=$(FIGHT)) $(if $(OVERVIEW),OVERVIEW=$(OVERVIEW)) $(if $(BASE),BASE=$(BASE)) $(if $(DEMO),DEMO=$(DEMO)) $(if $(SEGS),SEGS="$(SEGS)") $(if $(MVKPERF),MVKPERF=$(MVKPERF)) \
	  $(if $(SIM),$(BAR_WRAP) sim-game --) \
	  $(PERF)/bin/perf-run.sh $(NAME)'
